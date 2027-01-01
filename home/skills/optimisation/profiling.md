# Profiling

A profile tells you where the time or memory goes. Classify the problem first
(the table in [SKILL.md](SKILL.md)), because a CPU profile of a program that
is waiting still shows you a hot function, and it is the wrong one.

## Profiling first

Never optimise from a guess about which function is slow. Guesses are wrong
often enough that "optimising" the wrong function is the default outcome.

- **Sampling profiler over manual timing** for finding the hot path:
  `perf record`/`perf report` (Linux, any compiled language), `py-spy` or
  `scalene` (Python, no code changes needed), `0x` or `clinic.js` flamegraphs
  (Node/TypeScript), `cargo flamegraph` (Rust, wraps `perf`). A flamegraph
  answers "where does time go" in one pass; scattered `time.time()` calls
  answer it one guess at a time.
- **Profile a realistic workload**, not a microbenchmark's input. A profile
  of a 10-item test fixture points at setup and warm-up, not the algorithmic
  hot path that shows up at real scale.
- **Re-profile after the fix.** The bottleneck you fixed is rarely the only
  one; the next-hottest function is now the bottleneck, and it may not be the
  one you expected.
- **Distinguish CPU-bound from I/O- or lock-bound** before reaching for SIMD
  or algorithmic rewrites: wide bars in `read`/`recv`/futex wait mean the fix
  is concurrency or I/O batching (see `programming`'s `concurrency.md`), not
  vectorization.

## Tools per language

| Language | Profiling | Benchmarking |
|---|---|---|
| Rust | `cargo flamegraph`, `samply` | `criterion` |
| C, C++ | `perf`, `samply`, `heaptrack` | Google Benchmark |
| Go | `pprof` (`go tool pprof`, `net/http/pprof`) | `go test -bench=.` (`testing.B`), `benchstat` |
| Java, JVM | JFR, `async-profiler` | JMH |
| Minecraft mod | `spark` | `/tick sprint`, with spark running |
| C# | `dotnet-trace`, PerfView | `BenchmarkDotNet` |
| Python | `py-spy`, `scalene` | `pyperf`, `pytest-benchmark` |
| TypeScript, Node | `--cpu-prof`, `clinic.js`, `0x` | `mitata`, `tinybench` |
| Shell | `perf`, `strace -c -f` | `hyperfine` |
| Nix | `--eval-profiler flamegraph` | `hyperfine` |
| SQL | `EXPLAIN (ANALYZE, BUFFERS)`, `pg_stat_statements` | `pgbench` |

The language files say how to run each one.

## Native code on Linux

| Question | Command |
|---|---|
| Is it CPU, and how well is it used? | `perf stat -r 10 ./app` |
| Which functions are hot? | `perf record -F 99 -g --call-graph fp -- ./app` (`-p PID` for a live one) |
| Read the result as text | `perf report --stdio --no-children --percent-limit 1` |
| Save a profile for a viewer | `samply record --save-only -o profile.json.gz ./app` |
| Which system calls? | `strace -c -f ./app`, or `perf trace -s ./app` (far cheaper) |
| Where does it wait? | `perf record --off-cpu`, or bcc's `offcputime -f -p PID 10` |
| Which lock? | `perf lock contention -b -a` |
| Is the scheduler late? | `perf sched record`, then `perf sched timehist` |
| False sharing | `perf c2c record`, then `perf c2c report --stdio` |
| Who allocates? | `heaptrack ./app`, then `heaptrack_print` |
| Frames and zones in a game or UI | Tracy |

An agent cannot look at a flame graph in a browser. Ask for text: `perf
report --stdio`, folded stacks, or the JSON. Give the user the picture.

On macOS use `samply`, `sample <PID> 10 -file out.txt`, or `xcrun xctrace
record --template "Time Profiler"`.

## Make the stacks readable

- Build optimised **and** with symbols. A debug build has a different hot
  path.
- `--call-graph fp` is cheapest but needs frame pointers
  (`-fno-omit-frame-pointer`) in the program and its libraries.
- `--call-graph dwarf` works without them. The files are large, and deep
  stacks are cut off.
- `--call-graph lbr` is cheap on CPUs that have it, and shallow.
- `[unknown]` means missing symbols or a JIT. Get the debug info, or the
  runtime's own profiler.

## Reading a profile

- **Width is time. Left to right is not.** Flame graphs sort by name.
- **Self time** is work in that function. **Inclusive time** adds what it
  calls. Look for wide self time, then for a wide caller you could call less.
- **Many small bars of the same kind** (`malloc`, `memcpy`, hashing) add up.
  Search for the name and read the total.
- **Work out the ceiling.** Removing a 10% bar completely gives 1.1x.
- **Compare two profiles** with a differential flame graph
  (`difffolded.pl -n before after`, or `inferno-diff-folded`) rather than by
  eye.

## Traps

- **Waiting is invisible** on a CPU profile. Off-CPU tools show it, and idle
  worker threads fill them with noise, so filter to the request's thread.
- **Safepoint bias.** Some managed-runtime samplers only see certain points
  in the code and blame the wrong line.
- **Skid.** A sample lands a few instructions late. Trust the function more
  than the line. `:pp` on the event helps where the CPU supports it.
- **Lockstep.** Sample at 99 Hz, not 100, so you do not follow a timer.
- **Short runs.** A process that lives for milliseconds gives few samples.
  Loop it, or count with `perf stat -r`.
- **The profiler has a cost.** Instrumenting tools (Valgrind, `cProfile`)
  slow small functions most. Never take a timing from a profiled run.
- **Averages hide the slow case.** For a stall that happens now and then,
  record all the time into a ring buffer and save it when it happens.

## A live or production process

1. Use a sampler that attaches: `perf -p`, `py-spy`, `async-profiler`,
   `pprof`, `dotnet-trace`. Ask before attaching to a live service.
2. Keep it short, and at a low rate.
3. Attaching `heaptrack -p` or a debugger can crash or stop the process. Do
   that on a copy.
4. `perf` may be refused. `kernel.perf_event_paranoid` controls it; in a
   container add `CAP_PERFMON`, not `CAP_SYS_ADMIN`. Changing either is the
   user's choice.
5. A VM may have no hardware counters. Sampling by time still works.
6. Profiles and heap dumps can hold secrets and user data. Treat the file
   like the data.
