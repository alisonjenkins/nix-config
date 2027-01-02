# 0086. Collect garbage once per host on the CI builder, not once per job

- Status: Accepted
- Date: 2027-01-02

## Context

On 2027-01-02 a `flake-check` that normally takes about a minute ran into its
30-minute timeout in `nix run .#update-policy`, a 1 s step. Two CVE scans and
the desktop build hung with it.

home-k8s-master-1's `/nix` had 42 GiB free and `min-free` was 50 GiB. Nix
remembers how much its last automatic collection could free
(`LocalStore::autoGC`, `availAfterGC`), but only inside one process. The daemon
starts a process for every client, so each job ran its own collection. Only one
can run at a time, each took about 4 minutes and freed almost nothing, and a
client that adds a path waits for its turn. Ten were in the queue.

## Decision

`modules.nixStoreSpace` checks free space every 5 minutes and runs one
`nix-store --gc` for the host: below 50 GiB free, until 100 GiB is free. When
the rest of the store is in use it logs a warning and waits an hour, or until
space drops another 5%. Builds carry on during it. `min-free` drops to 10 GiB,
as a last resort against a full disk.

The hourly clean-up of expired CI roots on the same host had never run since
boot: its timer override reset `OnBootSec` as well. It is fixed with this.

## Alternatives rejected

- **Only lower `min-free`.** The same queue forms, later, and nothing collects
  before the disk is nearly full.
- **Only grow the disk.** Worth doing too, but the queue comes back the next
  time it fills.
- **Set `min-free` in the CI jobs' `nix.conf`.** Nix does not send settings
  from that file to the daemon, apart from a few such as `max-jobs`.

## Consequences

- If a build writes more than 40 GiB between two checks, `min-free` is
  reached and jobs queue as before.
- A full store shows as a warning in `journalctl -u nix-store-space`, which
  says to free roots or grow the disk.

## Evidence

- Lock queue, worker finish times and free space on the host, 2027-01-02
  11:04-11:07 UTC.
- `modules/nix-store-space/tests`.

## Revisit when

Nix shares the result of an automatic collection between daemon processes.
