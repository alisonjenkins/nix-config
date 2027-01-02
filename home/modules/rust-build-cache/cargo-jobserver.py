"""Hold a machine-wide GNU make jobserver that every cargo build shares.

Cargo and rustc take their parallelism from a jobserver named in
CARGO_MAKEFLAGS instead of each assuming the whole machine, so two builds
running at once share the CPUs instead of each starting nproc jobs.

The jobserver is a FIFO holding one byte per spare job slot. This process
keeps it open (a FIFO drops its bytes once nobody has it open), and every
interval it checks whether any other process has the FIFO open. When none
does, every token must be home, so it drains the FIFO and writes the full
count back: tokens lost to a client that was killed while holding them come
back once the machine is idle.

Usage: cargo-jobserver PATH TOKENS [INTERVAL_SECONDS]
"""

import errno
import os
import signal
import stat
import sys
import time


def holders(path, me):
    """Count other processes with path open."""
    count = 0
    for pid in os.listdir("/proc"):
        if not pid.isdigit() or int(pid) == me:
            continue
        fd_dir = "/proc/%s/fd" % pid
        try:
            fds = os.listdir(fd_dir)
        except OSError:
            continue
        for fd in fds:
            try:
                if os.readlink(os.path.join(fd_dir, fd)) == path:
                    count += 1
                    break
            except OSError:
                continue
    return count


def refill(fd, tokens):
    """Drain whatever is in the FIFO, then write the full token count."""
    while True:
        try:
            if not os.read(fd, 4096):
                break
        except OSError as e:
            if e.errno in (errno.EAGAIN, errno.EWOULDBLOCK):
                break
            raise
    os.write(fd, b"+" * tokens)


def main():
    path = os.path.abspath(sys.argv[1])
    tokens = int(sys.argv[2])
    interval = int(sys.argv[3]) if len(sys.argv) > 3 else 60
    if tokens < 1:
        tokens = 1

    try:
        st = os.lstat(path)
        if not stat.S_ISFIFO(st.st_mode) or st.st_uid != os.getuid():
            sys.exit("%s exists and is not this user's FIFO" % path)
    except FileNotFoundError:
        os.mkfifo(path, 0o600)

    fd = os.open(path, os.O_RDWR | os.O_NONBLOCK)
    refill(fd, tokens)

    def stop(signum, frame):
        try:
            os.unlink(path)
        finally:
            sys.exit(0)

    signal.signal(signal.SIGTERM, stop)
    signal.signal(signal.SIGINT, stop)
    print("event=jobserver_ready path=%s tokens=%d" % (path, tokens),
          flush=True)

    me = os.getpid()
    while True:
        time.sleep(interval)
        if holders(path, me) == 0:
            refill(fd, tokens)


if __name__ == "__main__":
    main()
