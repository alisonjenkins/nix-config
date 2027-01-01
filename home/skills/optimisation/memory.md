# Memory

"Uses too much memory" has several causes, and each has a different fix. Find
out which one you have before changing code.

## Which number

| Number | What it tells you |
|---|---|
| RSS | Pages resident now, shared pages and mapped files included. Adding it up across processes counts shared pages several times |
| PSS, `Pss_Anon` in `/proc/<pid>/smaps_rollup` | This process's fair share. Use it to compare or add up processes |
| Live heap, from the allocator or runtime | What the program still holds |
| cgroup `memory.current` | What the limit counts, **page cache included**. Split it with `memory.stat`: `anon`, `file`, `slab` |
| cgroup `memory.pressure` | Whether tasks are stalling for memory. High `memory.current` with no stalls is usually harmless cache |
| Peak (`VmHWM`, cgroup `memory.peak`) | What decides an OOM kill. An average hides it |

## Leak, hoard, or just big

Record live heap and RSS over time, under a steady load.

| Live heap | RSS | Cause | Fix |
|---|---|---|---|
| Keeps growing | Keeps growing | A real leak, or a cache with no bound | Diff two heap snapshots; the type that grew and its allocation site is the answer |
| Flat, small | High and flat | The allocator is holding or fragmenting freed memory | The allocator section below |
| Flat, large | High | The program really holds that much | Load less, stream, smaller types |
| Spikes | Steps up, never comes down | One phase peaks, and the allocator keeps it | Cut the peak, then consider a trim |
| Small | High, mostly `Pss_File` | Mapped files | Usually nothing. The kernel takes it back |

A quick test on glibc: call `malloc_trim(0)`, from a debugger if need be, on
a process you may pause. If RSS drops a lot, the program had already freed
that memory. One server showed 1.80 GiB RSS against a 285 MiB peak live heap:
allocator arenas, not a leak.

**Check RSS after an "unload".** Dropping the object frees it to the
allocator, not always to the system. Measure before you claim the memory came
back.

## Use less

- **Stream instead of collecting.** Peak memory is often one big list, built
  only to be looped over once.
- **Fetch only the fields you use.** Ask for a count or `EXISTS`, not the
  rows.
- **Do not hold big values across a wait.** A full copy kept alive through a
  sleep or a network call costs its size for the whole wait, times the number
  of tasks.
- **Bound every cache and queue** by bytes, not by entries.
- **Count the workers.** Defaults of one per core multiply everything a
  worker holds. 44 workers at 5.7 MiB each was 250 MiB; 16 lost no
  throughput, and 8 lost 7 to 10% at peak. Sweep it, as with threads.
- **Shrink the type you have most of.** Field order, smaller integers,
  interned strings, an index instead of a pointer. Worth it only at millions
  of instances.

## The allocator

Change this after the program's own use is under control, and **measure both
RSS and speed**. Results differ a lot between programs.

- **glibc** makes up to 8 arenas per core, and each can hoard.
  `MALLOC_ARENA_MAX=2` is quick to try and often cuts RSS in a program with
  many threads. It also adds lock contention: in one server it made one path
  3.7 times slower. Time it before you ship it.
- **jemalloc** (maintained again, 5.4 in 2026) returns freed pages on a
  timer, which suits long-running servers. Tune it with `MALLOC_CONF`:
  `background_thread:true`, and a lower `dirty_decay_ms` for lower RSS at
  more CPU. It also has heap profiling. It
  is built for one page size, so a binary built for 4 KiB pages fails on an
  ARM64 kernel with 16 or 64 KiB ones.
- **mimalloc** is fast under contention, and can use more memory than either.
  Do not choose it to save memory without measuring.
- **musl's** default allocator is slow with many threads. A static musl
  binary with worker threads usually wants another one.
- **Transparent huge pages** set to `always` inflate RSS when allocations are
  sparse. Prefer `madvise`. They help large, dense, scanned heaps.

## Containers and OOM kills

- Confirm it: exit code 137, `OOMKilled`, or `oom_kill` in `memory.events`.
  Exit code 137 alone is only a SIGKILL.
- Tell the runtime about the limit, and leave room for what is not heap:
  stacks, code, buffers, native libraries. The language files have the flag.
- `memory.high` slows a process down before `memory.max` kills it.
- Raising the limit is a fair fix for a program that is just big. For a leak
  it only changes when it dies.

Tools for capturing a heap profile: [profiling.md](profiling.md).
