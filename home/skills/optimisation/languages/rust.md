# Rust

Start with the release build. A debug build can be tens of times slower and
its profile points at the wrong code.

## Profiling

Add a profile with symbols. Line tables do not change the generated code:

```toml
[profile.profiling]
inherits = "release"
debug = "line-tables-only"
strip = false
```

| Question | Command |
|---|---|
| CPU | `cargo build --profile profiling`, then `samply record target/profiling/app`, or `cargo flamegraph --profile profiling` |
| Who allocates, and how much | `heaptrack target/profiling/app`, no code change. `dhat` as the global allocator, which can also assert an allocation budget in a test |
| Heap of a live server | `tikv-jemallocator` with profiling on, read through `jemalloc_pprof` |
| Async tasks that hog a worker or never wake | `tokio-console` |
| Blocked threads | Off-CPU profile: [profiling.md](../profiling.md) |
| Benchmark with statistics | `criterion`, or `divan`, which also counts allocations |
| A count that does not wobble in CI | `gungraun` (was `iai-callgrind`) |

Traps:

- Wrap benchmark inputs **and** outputs in `std::hint::black_box`.
- `[profile.bench]` inherits `[profile.release]`, so a change there changes
  the benchmark too.
- Keep setup and `Drop` out of the timed part: criterion's `iter_batched`.
- Inlined functions vanish from the stack. Put `#[inline(never)]` on a
  suspect while you look, then remove it.

## What to change

Roughly in order of how often it pays:

1. **Cloning and allocating in a loop.** `String`, `Vec`, `format!` and
   `collect()` per item. Borrow, reuse a buffer with `clear()`, or start
   `with_capacity`.
2. **Unbuffered I/O.** `File` and `stdout` make a system call per write. Use
   `BufReader` and `BufWriter`, and lock stdout once.
3. **The default hasher.** SipHash resists hash flooding and is slow on short
   keys. Use `rustc-hash` or `foldhash` for keys an attacker does not
   control, and keep the default for the rest.
4. **Blocking an async worker.** Tokio's rule of thumb is 10 to 100 µs
   between `.await`s. Move longer work to `spawn_blocking`, or to rayon for
   CPU work. Use `std::sync::Mutex` for a short lock that is not held across
   an `.await`.
5. **Bounds checks in a hot loop.** Iterate, zip or use `chunks_exact`
   instead of indexing, or slice once before the loop so the compiler can see
   the length. Do not reach for `get_unchecked` first.
6. **Casts that stop vectorisation.** `as` from float to integer saturates.
   When the range is already known, clamp first and check the assembly with
   `cargo asm`.
7. **Large types moved around.** Box a rare, big enum variant. Box a huge
   future (`clippy::large_futures`).
8. **rayon on tiny items.** Use `with_min_len` or `par_chunks`, or it is
   slower than `iter()`.

`std::simd` still needs nightly. On stable, use auto-vectorisation, `wide`,
or intrinsics behind `is_x86_feature_detected!`.

## Build settings

Measure each one. Gains are often a few percent.

| Setting | Gives | Costs |
|---|---|---|
| `lto = "thin"` | Inlining across crates | Some link time |
| `lto = "fat"`, `codegen-units = 1` | A little more, smaller binary | Much slower builds. Use a separate dist profile |
| `panic = "abort"` | Smaller, slightly faster | No `catch_unwind`, no `Drop` on panic |
| `-C target-cpu=x86-64-v3` or `native` | AVX2 and friends | Crashes with an illegal instruction on an older CPU |
| PGO, then BOLT, with `cargo-pgo` | The largest gain on big branchy programs | Needs a realistic training run; BOLT is Linux only |
| Another `#[global_allocator]` | Less contention across threads | Can raise RSS: [memory.md](../memory.md) |

`lto = false` is not "off": it still does thin LTO inside the crate. Use
`"off"` for that. Rust has used the system allocator, not jemalloc, by
default since 1.32.

## Compile time

1. `cargo build --timings` shows the slow crate and the idle cores.
2. Drop unused dependencies and features. Split a crate everything waits on.
3. `debug = "line-tables-only"` in the dev profile keeps line numbers in
   panics.
4. A faster linker helps most on incremental builds. `rust-lld` has been the
   default on x86_64 Linux since 1.90; `mold` and `wild` are quicker still.
   Setup is in `programming`.
5. Use `cargo check` while editing. `cargo llvm-lines` finds generics that
   are copied out too many times.

Source to read first: the
[Rust Performance Book](https://nnethercote.github.io/perf-book/).
