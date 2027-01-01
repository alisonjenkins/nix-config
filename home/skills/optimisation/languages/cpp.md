# C and C++

Profile an optimised build with symbols: `-O2 -g -fno-omit-frame-pointer`.

## Profiling

| Question | Command |
|---|---|
| Hot functions | `perf record -F 99 -g -- ./app`, then `perf report --stdio --no-children` |
| Cache misses, branch misses | `perf stat -d ./app` |
| Who allocates, and the peak | `heaptrack ./app`, then `heaptrack_print` |
| Exact counts, same every run | `valgrind --tool=callgrind ./app` (many times slower) |
| Struct layout and padding | `pahole ./app` |
| Why a loop was not vectorised | GCC `-fopt-info-vec-missed`, Clang `-Rpass-missed=loop-vectorize` |
| Game or UI frames | Tracy |
| Slow compile | Clang `-ftime-trace` |

Avoid `gprof`: it instruments each call and distorts small functions.

## Benchmarking

Use Google Benchmark, with `benchmark::DoNotOptimize(result)` so the compiler
cannot delete the work and `ClobberMemory()` after writes. Compare two runs
with its `compare.py`, not by eye. See [../measuring.md](../measuring.md) for
noise.

## What to change

1. **Copies.** Pass big objects by `const&`, take views (`std::string_view`,
   `std::span`), and move when you hand over ownership. A view must not
   outlive its data.
2. **Allocations in a loop.** `reserve()` before filling, reuse a buffer by
   clearing it, and consider an arena or `std::pmr` for many objects that die
   together.
3. **Containers.** `std::vector` first. `std::list` and `std::map` chase
   pointers. A flat hash map (Abseil, Boost `unordered_flat_map`) usually
   beats `std::unordered_map`, but moves its elements, so pointers into it do
   not stay valid.
4. **Data layout.** Keep hot fields together and move cold ones out. Use a
   struct of arrays when a loop reads one field of many items.
5. **`noexcept` move constructors.** Without it `std::vector` copies when it
   grows.
6. **False sharing.** Put counters written by different threads on separate
   cache lines with `alignas`. Confirm with `perf c2c` first.
7. **Aliasing.** `__restrict` lets a loop vectorise. It is a promise: if the
   pointers do overlap, the result is undefined.
8. **Virtual calls in a hot loop.** Mark classes `final`, or sort the work by
   type.

Do not write `return std::move(local);`. It stops the compiler removing the
copy.

## Build settings

Try them in this order, and measure each one.

| Setting | Use |
|---|---|
| `-O2`, then `-O3` | `-O3` is not always faster; it makes bigger code. GCC vectorises at `-O2` from version 12, but cautiously |
| `-flto=thin` (Clang), `-flto` (GCC) | Inlining across files |
| `-march=x86-64-v3` | AVX2. Crashes on older CPUs. `-march=native` is for this machine only |
| Profile-guided optimisation | `-fprofile-generate`, run a realistic workload, then `-fprofile-use`. Good for branchy code |
| BOLT | Reorders the finished binary. For large programs, after PGO |
| A different allocator | [../memory.md](../memory.md) |

- `-ffast-math` and `-Ofast` change results and break NaN checks. Ask first.
  Clang 19 deprecates `-Ofast`.
- Keep the hardening flags unless the user decides otherwise and the cost is
  measured.
- Run the sanitizers after a low-level change, in a separate build. Never
  time a sanitizer build.
