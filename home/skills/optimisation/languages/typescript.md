# TypeScript and JavaScript

Types do not change speed at run time. Work out first which of three things
is slow: the server, the browser page, or the build.

## Profiling Node and Bun

| Question | Command |
|---|---|
| CPU | `node --cpu-prof --cpu-prof-dir=prof app.js`, then open the `.cpuprofile` in Chrome DevTools or speedscope |
| A live process | `node --inspect app.js`, then `chrome://inspect`. Turn it on later with `kill -USR1 PID`. Keep the port on localhost |
| Who allocates | `node --heap-prof app.js` |
| A leak | `node --heapsnapshot-signal=SIGUSR2 app.js`. Take two snapshots and use DevTools' Comparison view. A snapshot pauses the process and can need as much memory again |
| Is the event loop blocked? | `perf_hooks.monitorEventLoopDelay()`. A high p99 means something synchronous is hogging it |
| GC | `node --trace-gc app.js` |
| Native frames too | `perf record` on `node --perf-basic-prof app.js` |
| Bun | `bun --cpu-prof app.ts`, `bun --heap-prof app.ts` |
| HTTP load | `autocannon` |
| Microbenchmark | `mitata`, `tinybench`, `vitest bench` |

Traps:

- Return or use the result, or V8 deletes the work.
- Let it warm up. The first runs are interpreted.
- Passing several object shapes through one helper in the same process slows
  the later cases. Run each case in its own process.
- Production reads `NODE_ENV=production`. Frameworks are slower without it.

## What to change on the server

1. **Waits in a row.** `await` in a loop runs one at a time. Use
   `Promise.all`, with a limit on how many at once.
2. **Synchronous work on the event loop.** `readFileSync`, `JSON.parse` of a
   huge body, sync crypto, a slow regular expression. Stream it, split it, or
   move it to a worker thread.
3. **Workers with large data.** Transfer the `ArrayBuffer` in the transfer
   list, or share it. The default copies it. A worker does not pay for a task
   of a millisecond or two.
4. **The wrong collection.** `array.includes` or `find` in a loop: use `Set`
   or `Map`. Spreading an accumulator inside `reduce` copies it every time.
5. **Copies of views.** `subarray` shares memory, `slice` copies on a
   `Uint8Array`.
6. **Hot objects with changing shapes.** Set every property in the same order
   in the constructor, and avoid `delete`. This matters only in proven hot
   code.

| Setting | Use |
|---|---|
| `NODE_COMPILE_CACHE=<dir>` | Faster start for a command-line tool. The first run is slower |
| `--max-old-space-size=<MiB>` | Heap limit. In a container set it below the limit, with room for buffers, which live outside the heap |
| `--max-semi-space-size=<MiB>` | More room for young objects: fewer promotions, more memory |
| `UV_THREADPOOL_SIZE` (4) | File, DNS lookup, zlib and crypto work. Raise it when those queue up |
| `bun --smol` | Less memory, more GC |

## The browser page

Field data beats the lab: a fast laptop hides what a phone feels. Measure
production builds.

| Symptom | Look at | Usual fix |
|---|---|---|
| Main content late (LCP) | Network waterfall in the Performance panel | Do not lazy-load the main image; give it `fetchpriority="high"`; right size and format; fewer blocking scripts |
| Clicks feel slow (INP) | Long tasks, and the Interactions track | Split long tasks and yield between them; render less; move work to a worker |
| Layout jumps (CLS) | Layout Shift track | Give images and ads a size |
| Scrolling stutters | Purple bars, "forced reflow" warnings | Read layout first, then write; virtualise long lists; `content-visibility: auto` with `contain-intrinsic-size` below the fold |
| Too much script | Coverage panel, bundle analyser | Split by route; drop the heavy dependency; import from the module, not a barrel file |
| Component re-renders | React DevTools Profiler | Move state down; stable props; React Compiler before memoising by hand |

`performance.now()` is rounded in browsers, to 100 µs unless the page is
cross-origin isolated. Time a batch, not one call.

## Slow type checks and builds

- `tsc --extendedDiagnostics` shows where the time goes. `tsc
  --generateTrace dir` finds the expensive types.
- Turn on `incremental` and `skipLibCheck`. Give big unions and inferred
  return types an explicit name.
- TypeScript 7 (July 2026) has a compiler rewritten in native code. Try the
  upgrade before you restructure types for speed.

## Old advice to ignore

- "`try`/`catch` stops optimisation" and "never touch `arguments`": true of
  an engine V8 dropped in 2017.
- "`Object.create(null)` is the fastest map": use `Map`.
- `benchmark.js`: archived.
