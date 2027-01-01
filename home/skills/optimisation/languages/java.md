# Java and the JVM

Measure after warm-up. A JVM runs slowly for its first seconds while the JIT
compiles, so a short run times the compiler and not your code.

## Profiling

| Question | Command |
|---|---|
| CPU | `asprof -e cpu -d 30 -f cpu.html <pid>` (async-profiler flame graph) |
| CPU, as text | `asprof -e cpu -d 30 -o flat <pid>`, or `-o collapsed` to grep |
| Who allocates | `asprof -e alloc -d 30 -f alloc.html <pid>` |
| Waiting, I/O, sleeps | `asprof -e wall -t -d 30 -f wall.html <pid>` |
| Locks | `asprof -e lock -d 30 -f lock.html <pid>` |
| No extra tools allowed | `jcmd <pid> JFR.start duration=60s filename=app.jfr`, then `jfr view hot-methods app.jfr` (JDK 21+; on older JDKs open the file in JDK Mission Control) |
| What fills the heap | `jcmd <pid> GC.class_histogram`; then `jcmd <pid> GC.heap_dump /path/out.hprof` and Eclipse MAT |
| GC pauses | `-Xlog:gc*:file=gc.log` |
| Memory outside the heap | Start with `-XX:NativeMemoryTracking=summary`, then `jcmd <pid> VM.native_memory summary` |

Traps:

- **A heap dump pauses the program** and can be as big as the heap. It also
  contains every secret in memory. Ask before taking one in production.
- **`GC.class_histogram` and `GC.heap_dump` run a full GC first** by default.
- **Old samplers only see safepoints.** VisualVM's sampler and anything built
  on `ThreadMXBean` blame the wrong method in tight loops. async-profiler does
  not.
- **Heap is not RSS.** Thread stacks, metaspace, the code cache and direct
  buffers sit outside `-Xmx`. See [memory.md](../memory.md).

## Benchmarking

Use JMH for anything small. A hand-written `System.nanoTime()` loop is wrong
in ways you cannot see: the JIT deletes unused results and folds constants.

- Return the result, or pass it to `Blackhole.consume()`.
- Read inputs from a `@State` object, never from constants.
- Keep at least one fork. `@Fork(0)` mixes the JIT profiles of all the
  benchmarks.
- Add `-prof gc`. `gc.alloc.rate.norm` is bytes per operation, and it is far
  steadier than the time.

## What to change

1. **Algorithm and repeated work**, as in [techniques.md](../techniques.md).
2. **Allocation in hot paths.** Each one is cheap. Millions per second mean
   frequent GC and cold caches. Look for boxing, iterators, varargs, string
   building and lambdas that capture.
3. **Boxed collections.** `Map<Long, X>` or `List<Integer>` costs an object
   per entry. Use a primitive array, or a primitive collection library such as
   fastutil.
4. **Size collections up front**, and use `EnumMap` and `ArrayDeque` where
   they fit.
5. **Streams in the hottest loops only.** A plain loop is easier for the JIT.
   Elsewhere leave the stream alone.
6. **Call sites with three or more receiver types.** HotSpot inlines one or
   two and then gives up. Split the hot loop by type.
7. **Strings.** `+` on one line is fine since Java 9. `+=` in a loop is still
   quadratic, so use one `StringBuilder`.
8. **Exceptions as control flow.** Filling in the stack trace is the cost.
9. **Waiting.** Virtual threads (21) help code that blocks on I/O. They do
   nothing for CPU work. Before 24 they pin their carrier thread inside
   `synchronized`.
10. **Reflection and regex.** Cache the `MethodHandle` in a `static final`
    field, and the `Pattern` in a constant.

An object that never leaves the method may not be allocated at all (escape
analysis). Check with `-prof gc` before you pool it. **Pooling small objects
usually makes things worse**: they live long enough to reach the old
generation.

## Runtime settings

Change these after the code, and one at a time.

| Setting | Use |
|---|---|
| `-Xmx` | Too small: constant GC. Look at the live set after a full GC, and allow two to three times that as a first try |
| 32 GB heap | At about 32 GB, compressed pointers switch off and every reference doubles. 31 GB can hold more than 34 GB |
| G1 (the default) | Good balance. `-XX:MaxGCPauseMillis` is a goal, not a promise |
| `-XX:+UseZGC` | Very short pauses, for more memory and some throughput. On 21 and 22 also pass `-XX:+ZGenerational`. Generational is the default from 23 |
| `-XX:+UseParallelGC` | Best throughput for batch jobs that can pause |
| `-XX:MaxRAMPercentage` | Default 25% in a container. Leave room for memory outside the heap |
| `-XX:+UseCompactObjectHeaders` | JDK 25, off by default there and on by default from 27. Smaller objects, so less heap when there are many small ones |
| `-XX:AOTCache` | JDK 25: record with `-XX:AOTCacheOutput=app.aot`, then start with `-XX:AOTCache=app.aot`. Faster start-up |

A newer JDK is often the cheapest gain. Do not copy a long flag list from the
internet: many entries are already defaults, and some were removed.
