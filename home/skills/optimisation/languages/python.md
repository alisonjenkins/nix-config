# Python

Most wins come from not running Python bytecode in the hot loop: a better
algorithm, a built-in, or a library that does the loop in native code.

## Profiling

| Question | Command |
|---|---|
| CPU, no code change | `py-spy record --native -o out.svg -- python app.py` |
| A process that is already running | `py-spy top --pid PID`; `py-spy dump --pid PID` for one stack of each thread |
| Waiting as well as CPU | `py-spy record --idle`. Add `--gil` to see only threads that hold the GIL |
| Memory, native allocations included | `memray run -o out.bin app.py`, then `memray flamegraph out.bin` |
| CPU and memory per line | `scalene app.py` |
| Slow start | `python -X importtime app.py 2> import.log` |
| Exact call counts | `python -m cProfile -s cumtime app.py` |
| Microbenchmark | `python -m pyperf timeit`, then `python -m pyperf compare_to a.json b.json` |
| Whole program | `hyperfine --warmup 3 'python app.py'` |

Attaching `py-spy` to another process needs ptrace rights, so `sudo` or
`CAP_SYS_PTRACE`, in a container too.

Python 3.15 has a sampling profiler in the standard library: `python -m
profiling.sampling run --flamegraph app.py`, or `attach PID`. Without a format
flag it prints text you can read.

Traps:

- `cProfile` adds a cost to each call, so many small functions look worse
  than they are. Use it for counts and a sampler for time.
- `timeit` switches the garbage collector off. Code that makes many objects
  looks faster than it will be.
- `memory_profiler` is barely maintained and does not see native memory.

## What to change

1. **The data structure.** `in` on a list inside a loop, `list.pop(0)`,
   string `+=`, sorting again and again. Use `set`, `dict`, `deque`,
   `"".join`, `heapq`, `bisect`.
2. **Push the loop into C.** `sum`, `any`, `sorted(key=...)`, `itertools`,
   `collections.Counter`, `re`. A comprehension beats an `append` loop by
   less than people expect.
3. **Arrays and tables.** NumPy for numbers; Polars or DuckDB for tables.
   `df.apply` and `iterrows` still run Python for each row: rewrite them as
   column expressions.
4. **Batch I/O.** One query instead of N. Reuse one HTTP session. `asyncio`
   or threads for many waits at once. A blocking call inside `async def`
   stops every task.
5. **Cache pure functions** with `functools.lru_cache(maxsize=N)`. On a
   method it keeps `self` alive.
6. **More cores.** Processes for CPU-bound Python, with few large tasks,
   since arguments are pickled. Threads help when the work releases the GIL,
   as NumPy and most I/O do.
7. **Native code for what is left.** `mypyc` for typed modules, Cython, or
   Rust with PyO3. Send whole batches across: one call per item can lose to
   plain Python.

Smaller things: move a hot global or attribute into a local; compile a
regular expression once; `__slots__` or `@dataclass(slots=True)` to save
memory on millions of instances. Since 3.11 these do little for speed.

## Start-up

Read the `importtime` log first. Import heavy modules inside the function
that needs them. Python 3.15 adds `lazy import` (PEP 810) for the same thing;
errors then show up at first use.

## Memory

- Iterate instead of building a list. Read files in chunks.
- `tracemalloc` compares two snapshots to find a leak on the Python side.
- Before `os.fork()` in a pre-fork server, `gc.freeze()` keeps more pages
  shared.
- High RSS with a small Python heap: [memory.md](../memory.md).

## The interpreter

- A newer CPython is often the cheapest win. Check that it was built with
  `--enable-optimizations --with-lto`.
- **Free-threaded builds** (`python3.14t`) run Python threads in parallel,
  and run single-threaded code a little slower. Importing an extension that
  has not declared support turns the GIL back on, with a warning. Check
  `sys._is_gil_enabled()` before you trust a benchmark.
- On Linux, `multiprocessing` starts workers with `forkserver` since 3.14,
  not `fork`. Workers no longer inherit loaded data, and start more slowly.
- PyPy can be much faster on long pure-Python loops, and slower when the
  time is in C extensions.
