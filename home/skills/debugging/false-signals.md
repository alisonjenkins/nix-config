# Signals that lie

Each of these has reported "fine" while the system was broken. When one is
your only evidence, get better evidence.

## Process and service state

- **A clean exit is not a healthy exit.** A service can crash-loop while
  logging status 0 and no error. Look for a stale lockfile or single-instance
  guard left by an unclean shutdown, which makes each new start abort quietly.
- **"No failed units" is not health.** Restart limits and rate-limiting can
  suppress the failed state entirely, so a service flapping every few seconds
  shows green. Check restart counts and timestamps, not just active state.
- **A unit being active is not the workload working.** Active means the
  supervisor is satisfied, nothing more.

## Network

- **A handshake succeeding does not mean the protocol works.** A connection
  upgrade or accept can complete and then carry no data at all. Prove frames
  or bytes actually flow end to end.
- **L2 reachability is not L3/L4 reachability.** ARP resolving proves nothing
  about whether traffic is passing; a stateful firewall or killswitch can drop
  everything after ARP succeeds. Test with the protocol you care about, not
  `ping`.

## Remote devices and agent connections

- **A failed device tool call is not an offline device.** Remote Control,
  folder access and their bridges drop and redial on their own: one stream
  is ended by the server about every 25 minutes and is back in 1-10 s,
  sometimes ~100 s. A call that lands in that gap errors while the device
  is fine (decision 0072).
- **A stalled turn with heartbeats is a live device.** A long tool call can
  sit silent for several minutes and then finish. Wait it out; do not
  restart it or report the device gone.
- **Before saying a device is offline,** retry with backoff for at least
  2 minutes, then re-check with `get_device_info` or `list_devices` and one
  cheap read such as `device_list_dir`. Only several failures spread across
  that window count. When reporting, quote the error and say "the
  connection dropped", not "the device went offline". Retrying a failed
  call is not polling: it is how a dropped call is finished.
- **A "session went offline" notice is not the PC going off.** Claude
  Projects posts "~/git went offline" (or "A member's own session went
  offline; messages wait for it") when the Remote Control session idles or
  its stream drops. It reconnects by itself, often within minutes, and
  queued messages are delivered then. Say "the session is reconnecting";
  never tell the user their PC is off or ask them to check it unless a
  device call has also failed for the full retry window (decision 0076).

## Storage and mounts

- **A subpath resolving does not mean the mount is alive.** Cached lookups and
  adjacent paths keep answering while the root of the mount is broken. Pick a
  probe that hits the specific broken object directly.
- **Client-side attribute caching hides server-side truth.** If a check reads
  through a cache, it is reporting the cache's state, not the resource's.

## Configuration

- **A parser can reject one value and silently discard the whole section.**
  The only evidence may be a single terse log line. After any config change,
  grep the daemon's log for its rejection message; "nothing else errored" is
  not proof it worked.
- **A flag's name is not its behaviour.** A flag can encode an assumption from
  a different topology and do nothing, or the exact opposite of what it says.
  Verify the effect, not the intent.

## Reproduction

- **"It passes on retry" is not flakiness, it is a race.** Random,
  intermittent and load-dependent failures are concurrency issues until proven
  otherwise: a test that passes alone and fails in the suite, a bug that only
  appears on the faster machine, an import that fails one time in twenty. The
  retry that makes it go away suppresses the signal; it does not fix the
  fault. Find the shared state: the `programming` skill's `concurrency.md`
  covers where it hides.
- **Not reproducing is not evidence of absence.** It means your reproduction
  is missing a condition: load, ordering, a cold cache, a different clock, a
  second client.

## The general form

A signal produced by something *other than* the broken thing is not evidence.
Find the probe that touches the broken object itself.
