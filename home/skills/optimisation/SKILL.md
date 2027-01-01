---
name: optimisation
description: >-
  Use when making named code run faster or use less memory: profile a slow program, read a flame graph, optimise/optimize a hot path, benchmark a change, cut RSS or OOMs, fix a slow query, page or nix eval. Covers Rust, Python, TypeScript/JavaScript, Go, shell, Nix, C/C++, Java and Minecraft mods, C#, SQL. Not for a bare "make it faster" (requirements), slow CI (ci), a live incident (observability) or Claude token cost (token-efficiency).
metadata:
  summary: "Use to profile code or read a flame graph, optimise/optimize a slow hot path, benchmark, cut memory, CPU, RSS/OOM, slow SQL query, page, nix eval; any language."
---

# Optimisation

Measure, change one thing, measure again, keep it only if the number moved.
Your guess about what is slow is usually wrong, and so is the user's.

## The loop

1. **Set the target and the stop rule.** One number, one workload: "parse the
   50 MB file in under 1 s", "idle under 300 MB RSS". No number given: propose
   one and carry on. Stop when it is met, or when the next change costs more
   in complexity than it returns.
2. **Get a realistic workload.** Real input at real size, and a command that
   runs it the same way each time. A 10-item fixture profiles the setup code.
3. **Record the baseline** on an optimised build, several runs, with the
   commit, the flags and the machine. Measure the live version, not the one
   you assume is live.
4. **Classify before you profile**, with the table below. The wrong class
   means the wrong tool, and the wrong tool still shows you a hot function.
5. **Profile**, per [profiling.md](profiling.md). Work out the ceiling first:
   a function that is 10% of the time can give at most 1.1x, however fast you
   make it.
6. **Change one thing**, the cheapest that could reach the target. Order of
   attack: [techniques.md](techniques.md).
7. **Measure again** with the baseline command, old and new interleaved.
   Within the noise means no gain: revert it.
8. **Prove behaviour is unchanged.** Run the tests, and compare old and new
   output on awkward inputs.
9. **Write down what you kept and what you rejected, with numbers**, then
   profile again. The bottleneck has moved.

## Classify first

Compare CPU time with wall time (`perf stat`, or `time`: user + sys against
real).

| What you see | Class | Go to |
|---|---|---|
| CPU time ≈ wall time, one core busy | CPU-bound | CPU profile, then [techniques.md](techniques.md) |
| CPU time far below wall time | Waiting: disk, network, locks, sleeps, child processes | Off-CPU profile or trace ([profiling.md](profiling.md)). A CPU profile cannot show this |
| CPU time far above wall time, little gain from more threads | Contention, or too many threads | Lock profile ([profiling.md](profiling.md)); thread count against real cores and the container limit |
| `sys` is a large share | System calls, page faults, copies | `strace -c -f`, `perf trace -s` |
| Memory high or growing, OOM kills, swapping | Memory | [memory.md](memory.md) |
| Busy while it should be idle | Polling and timers | Count wakeups; replace the poll with an event |
| CPU and disk idle, GPU busy, or frames late | GPU or transfer | GPU timer queries; look for read-backs and copies |
| Slow only the first time | Start-up, cold cache | Measure cold and warm apart |

## Rules

- **Do less work before doing work faster.** Skip it, cache it, batch it or
  fix the algorithm first. Parallelism and SIMD come last.
- **Say which numbers you measured and which you read somewhere.** Gains
  quoted in these files come from other people's programs. They tell you what
  to try, never what to claim.
- **Never trade correctness silently.** Weaker durability, fast-math or a
  stale cache is the user's choice. Name it and ask.
- **Leave readable code alone when the gain is not measurable.**
- **Versions move.** Check the installed version before using a flag or API
  with a minimum version.

## Routing

Read the general file for the problem, then the language file.

| Doing | Read |
|---|---|
| Capturing and reading a profile: CPU, waiting, locks, heap, live process, production | [profiling.md](profiling.md) |
| Benchmarking, telling a gain from noise, proving a change | [measuring.md](measuring.md) |
| Choosing what to change: algorithm, batching, layout, parallelism, zero-copy, SIMD | [techniques.md](techniques.md) |
| High RSS, a suspected leak, OOM kills, allocators, container limits | [memory.md](memory.md) |
| Rust, including compile time | [languages/rust.md](languages/rust.md) |
| Python | [languages/python.md](languages/python.md) |
| TypeScript, JavaScript, Node, Bun, browser pages | [languages/typescript.md](languages/typescript.md) |
| Go | [languages/go.md](languages/go.md) |
| Bash and POSIX shell | [languages/shell.md](languages/shell.md) |
| Nix evaluation, builds, closure size | [languages/nix.md](languages/nix.md) |
| C and C++ | [languages/cpp.md](languages/cpp.md) |
| Java and the JVM | [languages/java.md](languages/java.md) |
| A Minecraft mod (Fabric, NeoForge): tick time, frame time | [languages/java-minecraft.md](languages/java-minecraft.md), after java.md |
| C# and .NET | [languages/csharp.md](languages/csharp.md) |
| PostgreSQL and SQLite | [languages/sql.md](languages/sql.md) |

Any other language: the loop and the general files still hold. Look up its
profiler and its optimised build flag first.

Related: `programming` for writing the change, `testing` for the regression
test, `requirements` when nobody has said what is slow or for whom, `ci` for
pipelines, `observability` for finding the slow part of a live system.
