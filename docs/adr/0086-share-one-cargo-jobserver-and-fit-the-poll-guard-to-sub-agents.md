# 0086. Share one cargo jobserver, and fit the poll guard to sub-agents

- Status: Accepted
- Date: 2026-12-19

## Context
The first night with the 0075 hooks and the PR 1374 skill rules (ali-desktop
generation 1688, live 2026-12-18T17:11Z, checked to 2026-12-19T08:00Z) showed:

- Sessions started after the switch cut blocking foreground time by about
  26%, auto-backgrounding by 72% and foreground polling by 84%.
- Sub-agents ignored the poll guard: 139 of 160 warnings were followed by
  another poll within 30 minutes. The advice ("let its exit notification
  wake you") cannot work there: only 3 of 43 background commands started in
  sub-agents ever got a notification.
- Sub-agents sized the Bash timeout just above their sleep (`sleep 178` with
  timeout 178000, 88 times), so the poll was never auto-backgrounded and
  blocked for the whole wait.
- The guard warned on `gh pr checks --watch` started with
  run_in_background, which the skills allow.
- At 23:24Z load was about 200 on 32 threads: two sessions built cargo at
  once. photon's `build-slot.sh` caps builds at 3 slots, but each still
  starts nproc jobs, and `cargo mutants` runs outside the slots.

## Decision
1. The poll guard skips calls with run_in_background, and reads `agent_id`
   (present when a hook fires inside a sub-agent) to give sub-agents their
   own advice: run the job in the foreground with a Bash timeout up to 10
   minutes, or return to the parent with the log path.
2. A Bash timeout within 60 s above the command's longest `sleep N` or
   `timeout N` is flagged, for waits of 30 s or more; shorter waits are
   left alone. A sub-agent running its own job in the
   foreground is not, since that is its advice.
3. `modules.rustBuildCache.jobserver` runs one GNU make jobserver (a FIFO
   with nproc - 1 tokens, held by the `cargo-jobserver` user service) and
   exports CARGO_MAKEFLAGS to login shells and environment.d. Cargo and
   rustc inherit it, so concurrent builds share the CPUs and a lone build
   still gets all of them. When no process has the FIFO open the service
   refills it, so tokens leaked by a killed build come back once idle.
   Compiles that the sccache server runs get the server's own jobserver,
   not the FIFO. Cargo still holds a token for each wrapper call, so the
   number of concurrent compiles stays bounded, but their codegen threads
   draw from sccache's pool.

## Alternatives rejected
- CARGO_BUILD_JOBS = nproc / slots: slows a lone build, and misses builds
  outside build-slot.
- MAKEFLAGS: make would treat it as a parent jobserver and run serial
  makefiles in parallel.
- Fewer build-slot slots: lives in one repo, and misses cargo mutants.

## Consequences
- Builds of any repo share 31 + one token per running build. Codegen
  threads inside sccache-served compiles are outside that count, so when
  load runs high during concurrent builds, look at the sccache pool too.
- If the service is down, cargo warns once that it cannot reach the
  jobserver and runs with its own -j. The FIFO is removed on stop, so builds
  started afterwards never attach to an unrefilled pool; builds already
  running keep the old pool until they exit, and can drop to one job each if
  a killed client took tokens with it.
- cargo-mutants starts its own CPU-sized jobserver by default and replaces
  CARGO_MAKEFLAGS for its children. Run it with `--jobserver=false` (the
  Rust testing skill and `just update-policy-mutants` do) so its builds draw
  from the shared pool.
- Test binaries (`cargo test` harness threads) and nix daemon builds do not
  use the jobserver; nix is capped separately (max-jobs 4, cores 8).

## Evidence
Overnight transcripts and Loki on ali-desktop, joined by tool_use_id
(project thread 2026-12-19). A local test with 6 crates and 4 CPUs: peak
concurrent rustc 4 without the jobserver, 2 with one token; a token stolen
and dropped came back on the next idle check.

## Revisit when
Load on ali-desktop still passes about 2x the thread count during agent
builds, or sub-agents keep re-polling after the new advice.
