# Measuring

How to tell whether a change made the program faster, and how to prove it did
not change anything else. Finding what to change is
[profiling.md](profiling.md).

## Benchmarking

A benchmark answers one question: did this change make this code measurably
faster, on this machine, for this input shape. Anything the harness does not
control for turns that answer back into a guess.

- **Use a real benchmarking harness**, not a hand-rolled loop around
  `time.time()`/`Instant::now()`: `criterion` (Rust), `pyperf` or
  `pytest-benchmark` (Python), `tinybench` or `mitata` (TypeScript/Node),
  `hyperfine` (any CLI/process-level benchmark). A hand-rolled timer misses
  warm-up, JIT/cache effects, and statistical noise; its number looks precise
  and is not.
- **Report a distribution, not a single number.** Wall-clock time on a shared
  machine varies run to run; mean + variance (or median + percentiles) tells
  you whether a 3% difference is real or noise. A single before/after number
  cannot.
- **Pin down what varies.** Same machine, same input size and shape, same
  build flags (`--release` for Rust, not a debug build), background load
  quiesced. A run on a thermally throttled laptop or a debug build measures
  the throttling or the missing optimizations, not the change.
- **Benchmark the boundary a caller actually crosses**, not an internal
  helper in isolation, unless profiling proved that helper the bottleneck. A
  micro-benchmark of a function that is 2% of runtime proves nothing about
  the program's speed.
- Commit the benchmark alongside the change it justifies, as a bug fix ships
  with a regression test (see `testing` skill). A performance claim with no
  reproducible benchmark cannot be checked by the next person, including
  future-you.

## Traps that give a wrong answer

- **Running all of A, then all of B.** Heat, clock speed and background load
  drift, and the drift lands on one side. Interleave the runs.
- **Assuming a normal distribution.** Latency is skewed. Compare medians, or
  use a rank test: Go's `benchstat` and Google Benchmark's `compare.py` use
  Mann-Whitney U.
- **Code layout.** An unrelated edit, the link order, even the size of the
  environment moves code and stack addresses, and can shift a tight loop by
  several percent. Repeating the same binary gives a tight, wrong interval.
  Check a small win with an instruction count.
- **A load generator that waits for the reply.** When the server stalls, it
  stops sending, so the stall goes missing from the p99 (coordinated
  omission). Use a fixed arrival rate: `wrk2`, or k6's arrival-rate executors.
- **The compiler deleted the work.** An unused result is dead code. Pass
  inputs and outputs through the harness's black box.
- **Shell start-up in a short command.** `hyperfine -N` runs it without a
  shell. `poop` also reports peak RSS and hardware counters.
- **One side is stale or different.** Check that both builds have the same
  flags and features. A disabled default feature has silently dropped SIMD
  and threads, and looked like a 3x code regression.
- **The new path never ran.** Check that the optimised code or format is the
  one in use. A server asked for a smaller image format can silently send the
  old one, and the numbers then compare the old path with itself.
- **Counting repeats as work.** Count new results, not output events. A video
  sender can report 30 frames a second while capturing a new picture every
  two seconds.
- **An old baseline.** Compare with the current version of what you would
  keep. A new toolchain looked like a big win against a five-month-old
  compiler, and the current stable release had most of the same gain.
- **Cold and warm mixed together.** Measure them apart. The first run pays
  for the page cache, the JIT and the connection pool.
- **Too many counters.** `perf stat` time-slices when it runs out of hardware
  counters. A percentage in the last column means the value is an estimate.

To quiet a Linux machine: fix the CPU governor, turn turbo off, pin the
process with `taskset`, and keep it on one L3 cache (`lscpu -e`). Put the
settings back afterwards. They change the whole machine, so ask first on one
that is not yours.

## Proving a change in a layered system

For a change deep in a big program (an editor, a runtime, a build), where the
effect is diluted by everything around it.

- **Count instructions, then time them.** `valgrind --tool=callgrind` or
  `perf stat` gives a count that repeats to within a percent; wall time on a
  shared machine does not. Confirm a count win with interleaved wall-time runs
  (alternate base and candidate each round, at least 30 rounds, compare
  medians).
- **Measure on the real workload and label the rest as synthetic.** A gain on a
  fixture routinely shrinks or disappears on the real configuration. Report
  real-workload numbers first, synthetic ones second, and say which is which.
- **Check a hot spot on the real workload before fixing it.** A call that
  dominated a micro-benchmark can be negligible in the real program. Rank by
  the real profile.
- **Deferring work moves it.** Lazy-loading takes work off the startup path and
  puts it on first use: measure first-use latency too. Add a test that triggers
  the lazy path and checks the result is set up: a plugin whose own files
  already defined the command at startup bypassed its lazy-load stub, and the
  command ran against an unconfigured plugin.
- **Behaviour-preserving changes want a differential test.** Run the same
  inputs through the reference (the stock build, the old code) and compare
  results and their order, with awkward inputs in the corpus. Keep expected
  failures in one status table so a fixed bug shows up as an unexpected pass.
- **Show the test can fail.** Break the reference model or inject a mutation
  and see the test go red. A test that passes on unmodified code cannot pin a
  speedup; say so in the PR rather than implying it does.
- **A cache of misses needs an invalidation argument.** Coarse filesystem
  timestamps leave a directory's modification time unchanged when a file
  appears in the same tick, so a miss cached against it can go stale. If no
  argument holds, do not cache.
- **Write down what you rejected, with the numbers.** Neutral and slower ideas
  go in the PR or a doc so the next person does not retry them.
