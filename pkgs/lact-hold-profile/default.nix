{ writers, ... }:
# `lact-hold-profile [--yield-to <glob>] <name>` holds a LACT profile until it
# gets SIGTERM.
# lactd drops a hold when its connection closes, for whatever reason, and goes
# back to the profile it had before. So a crash or a restart releases it too,
# and nothing is written to LACT's config.
# Exits 75 when the hold is lost, so that a supervisor can take it again.
# lactd applies the newest hold. With --yield-to, this one gives way: it is not
# taken while a file matches the glob, and a later hold on another profile may
# cover it. lactd comes back to it when that one ends.
writers.writePython3Bin "lact-hold-profile" { } ''
  import argparse
  import glob
  import json
  import os
  import select
  import signal
  import socket
  import sys
  import time

  parser = argparse.ArgumentParser(prog="lact-hold-profile")
  parser.add_argument("--yield-to", metavar="GLOB")
  parser.add_argument("profile")
  options = parser.parse_args()
  name = options.profile
  socket_path = os.environ.get("LACT_SOCKET", "/run/lactd.sock")
  check_seconds = float(os.environ.get("LACT_HOLD_CHECK_SECONDS", "30"))
  # lactd answers in milliseconds, but not while it applies GPU settings.
  reply_seconds = 30


  def log(message):
      print("lact-hold-profile: " + message, file=sys.stderr, flush=True)


  def lost(reason):
      log("lost {!r}: {}".format(name, reason))
      sys.exit(75)


  def must_yield():
      return options.yield_to is not None and bool(glob.glob(options.yield_to))


  def request(sock, replies, command, args):
      message = {"command": command, "args": args}
      try:
          sock.sendall(json.dumps(message).encode() + b"\n")
          line = replies.readline()
      except OSError as err:
          lost("{} failed: {}".format(command, err))
      if not line:
          lost("lactd closed the connection")
      reply = json.loads(line)
      if reply.get("status") != "ok":
          log("{} for {!r} refused: {}".format(
              command, name, reply.get("data")))
          sys.exit(1)
      return reply.get("data")


  def hold_until_yield():
      with socket.socket(socket.AF_UNIX, socket.SOCK_STREAM) as sock:
          sock.settimeout(reply_seconds)
          sock.connect(socket_path)
          with sock.makefile() as replies:
              hold = request(sock, replies, "hold_profile", {"name": name})
              log("holding {!r} (hold {})".format(name, hold))
              while True:
                  profiles = request(sock, replies, "list_profiles", {})
                  current = profiles["current_profile"]
                  # A config reload clears the profile but keeps the hold.
                  covered = options.yield_to is not None and current is not None
                  if current != name and not covered:
                      lost("lactd's current profile is {!r}".format(current))
                  # Checked after the hold as well, for a file that appeared
                  # just before it.
                  if current == name and must_yield():
                      log("released {!r}: {} exists".format(
                          name, options.yield_to))
                      return
                  # lactd sends nothing unasked, so readable means the
                  # connection closed.
                  if select.select([sock], [], [], check_seconds)[0]:
                      lost("lactd closed the connection")


  signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
  while True:
      if must_yield():
          log("waiting to hold {!r}: {} exists".format(name, options.yield_to))
          while must_yield():
              time.sleep(check_seconds)
      hold_until_yield()
''
