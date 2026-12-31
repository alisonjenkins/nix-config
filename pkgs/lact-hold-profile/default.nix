{ writers, ... }:
# `lact-hold-profile <name>` holds a LACT profile until it gets SIGTERM.
# lactd drops a hold when its connection closes, for whatever reason, and goes
# back to the profile it had before. So a crash or a restart releases it too,
# and nothing is written to LACT's config.
# Exits 75 when the hold is lost, so that a supervisor can take it again.
writers.writePython3Bin "lact-hold-profile" { } ''
  import json
  import os
  import select
  import signal
  import socket
  import sys

  if len(sys.argv) != 2:
      print("usage: lact-hold-profile <profile>", file=sys.stderr)
      sys.exit(2)
  name = sys.argv[1]
  socket_path = os.environ.get("LACT_SOCKET", "/run/lactd.sock")
  check_seconds = float(os.environ.get("LACT_HOLD_CHECK_SECONDS", "30"))
  # lactd answers in milliseconds, but not while it applies GPU settings.
  reply_seconds = 30


  def log(message):
      print("lact-hold-profile: " + message, file=sys.stderr, flush=True)


  def lost(reason):
      log("lost {!r}: {}".format(name, reason))
      sys.exit(75)


  def request(command, args):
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


  signal.signal(signal.SIGTERM, lambda *_: sys.exit(0))
  sock = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
  sock.settimeout(reply_seconds)
  sock.connect(socket_path)
  replies = sock.makefile()

  hold = request("hold_profile", {"name": name})
  log("holding {!r} (hold {})".format(name, hold))

  while True:
      # lactd sends nothing unasked, so readable means the connection closed.
      if select.select([sock], [], [], check_seconds)[0]:
          lost("lactd closed the connection")
      # A config reload clears the profile but leaves the hold in place.
      current = request("list_profiles", {})["current_profile"]
      if current != name:
          lost("lactd's current profile is {!r}".format(current))
''
