# C# and .NET

Measure a Release build, run outside the debugger. A Debug build turns most
optimisation off.

## Profiling

| Question | Command |
|---|---|
| Is it CPU, GC or the thread pool? | `dotnet-counters monitor -p PID` |
| Hot methods | `dotnet-trace collect -p PID --format Speedscope` |
| Who holds memory | `dotnet-gcdump collect -p PID`, twice, and compare |
| Everything, on Windows | PerfView, or the Visual Studio profiler |
| Native and kernel frames on Linux | `perf`, with `DOTNET_PerfMapEnabled=1` set at start |

Traps:

- Thread pool queue length rising while the CPU is idle means starvation:
  something blocks with `.Result`, `.Wait()` or sync I/O. Fix the blocking
  call rather than raising the thread count.
- Early calls run unoptimised code. Warm up before you measure.
- A `dotnet-gcdump` forces a full collection, so the process pauses.

## Benchmarking

Use BenchmarkDotNet with `[MemoryDiagnoser]`. It handles warm-up and noise,
and refuses a Debug build. Return the result from the method so the work is
not removed. Do not write a `Stopwatch` loop.

## What to change

1. **Allocations.** Slice with `Span<T>` or `ReadOnlySpan<char>` instead of
   `Substring`. Rent large buffers from `ArrayPool<T>.Shared`, and return
   them once only.
2. **Strings.** `StringBuilder` in loops, and `string.Create` or
   interpolation for single ones. Compare with `StringComparison.Ordinal`.
3. **LINQ in a hot loop.** A plain loop avoids the delegates and enumerators.
   Recent .NET versions have narrowed the gap, so measure first.
4. **Collections.** Give the capacity. `FrozenDictionary` for a table built
   once and read often, `SearchValues<T>` for finding any of a set of
   characters.
5. **Regex.** `[GeneratedRegex]` moves the work to compile time.
6. **JSON.** The `System.Text.Json` source generator avoids reflection.
7. **Boxing.** A struct passed as `object` or as an interface allocates.
8. **Async.** `ValueTask` only helps when the call usually finishes at once.
   Await it once only. Use `Task.WhenAll` for independent waits.
9. **Exceptions as control flow.** Use `TryParse` and friends.
10. **Entity Framework.** Look at the SQL first: N+1 queries, and
    `AsNoTracking()` for reads. See [sql.md](sql.md).

## Runtime and build settings

| Setting | Use |
|---|---|
| `ServerGarbageCollector` | More throughput, more memory |
| DATAS | On by default with server GC since .NET 9. It shrinks the heap when load is low. If throughput fell after an upgrade, time it with `DOTNET_GCDynamicAdaptationMode=0` |
| `DOTNET_GCHeapHardLimit` | Caps the heap in a container. The value is hexadecimal |
| `PublishReadyToRun` | Faster start, bigger files |
| `PublishAot` | Fastest start and least memory. No run-time code generation and limited reflection |
| Tiered compilation and dynamic PGO | On by default (PGO since .NET 8). Leave them on |

A newer .NET release is often a free gain. Measure after the upgrade, before
you tune by hand.
