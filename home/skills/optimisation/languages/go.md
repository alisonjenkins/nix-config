# Go

Go ships the tools you need. Use `pprof` for work, the execution tracer for
waiting.

## Profiling

| Question | Command |
|---|---|
| CPU of a benchmark | `go test -run='^$' -bench=Name -cpuprofile=cpu.out`, then `go tool pprof -http=:0 cpu.out` |
| CPU of a live server | `import _ "net/http/pprof"`, then `go tool pprof -http=:0 'http://localhost:6060/debug/pprof/profile?seconds=30'` |
| Who allocates (GC pressure) | `go tool pprof -sample_index=alloc_space .../debug/pprof/heap` |
| What is still held (leak) | `-sample_index=inuse_space`; compare two with `-base old.pb.gz` |
| Goroutine leak | `.../debug/pprof/goroutine?debug=1`, twice, and see which stack grew |
| Locks and channels | `.../mutex` and `.../block`, after turning them on |
| Waiting, scheduler, GC pauses | `curl -o trace.out '.../debug/pprof/trace?seconds=5'`, then `go tool trace trace.out` |
| Slow `init` | `GODEBUG=inittrace=1 ./app` |
| GC behaviour | `GODEBUG=gctrace=1 ./app` |

Never expose `/debug/pprof` to the internet. Bind it to localhost or an admin
port.

Traps:

- A CPU profile does not show waiting. For wall time, use the tracer or
  `fgprof`.
- Block and mutex profiles are **empty until you turn them on**, with
  `runtime.SetBlockProfileRate` and `runtime.SetMutexProfileFraction`. Both
  cost something, so sample.
- The heap profile samples about once per 512 KiB, so small, rare allocations
  can be missing.
- For a rare stall, keep a `runtime/trace.FlightRecorder` (1.25) running and
  save it when a request is slow.

## Benchmarking

```bash
go test -run='^$' -bench=. -benchmem -count=10 > old.txt
# make the change
go test -run='^$' -bench=. -benchmem -count=10 > new.txt
benchstat old.txt new.txt
```

`benchstat` prints `~` when the difference is noise. Believe it. Write new
benchmarks with `for b.Loop()` (1.24): it keeps setup out of the timing and
stops the compiler deleting the work. In 1.24 and 1.25 it also blocked
inlining in the loop body, which could show allocations that production does
not have.

## What to change

1. **Allocations.** The usual cause of high GC time. Find out why a value
   escapes with `go build -gcflags=-m`. Preallocate with
   `make([]T, 0, n)`, use `strings.Builder` and `strconv` rather than
   `fmt.Sprintf` in a hot path, and avoid needless `[]byte` to `string`
   round trips.
2. **Interfaces and reflection in hot loops**: `any` boxing, `reflect`,
   `encoding/json` on big payloads.
3. **Buffered I/O.** `bufio.Reader` and `bufio.Writer`. Reuse one
   `http.Client`, and read the body to the end so the connection is reused.
4. **`sync.Pool`** for large, short-lived buffers. Do not put very large ones
   back, or the pool pins them.
5. **Lock contention.** Shorten the critical section or shard the lock. For a
   counter use `atomic`. `RWMutex` only helps when reads are long.
6. **Too many goroutines.** Bound them with a worker pool or
   `errgroup.SetLimit`.
7. **A small slice that keeps a huge array alive.** Use `slices.Clone`.

## Runtime and build settings

| Setting | Use |
|---|---|
| Profile-guided optimisation | Put a production CPU profile at `default.pgo` in the main package. The Go team reports 2 to 14%. Refresh it as the code changes |
| `GOGC` (100) | Higher: less GC CPU, more memory |
| `GOMEMLIMIT` (off) | Soft limit. Set it somewhat below the container limit. Too close to the live heap and the GC never stops running |
| `GOMAXPROCS` | Follows the container's CPU limit on Linux since 1.25, when `go.mod` says 1.25 or later. Before that, set it or use `automaxprocs` |
| `GOAMD64=v3` | AVX2 and BMI. Crashes on older CPUs |

A newer Go release is often a free gain: new map (1.24), new garbage
collector (default in 1.26). Re-measure after the upgrade before hand-tuning.
