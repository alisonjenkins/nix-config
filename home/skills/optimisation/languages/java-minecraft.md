# Minecraft mods

Read [java.md](java.md) first. This file adds the game's own budget, tools
and traps.

Two separate budgets:

| Side | Measure | Budget |
|---|---|---|
| Server (also inside single-player) | MSPT, milliseconds per tick | 50 ms, which is 20 TPS |
| Client | Frame time | 16.7 ms at 60 FPS |

**Measure MSPT, not TPS.** TPS stays at 20 until a tick passes 50 ms, so a mod
that takes ticks from 15 ms to 45 ms looks free.

## Ask the version first

It decides the Java version, the names and the API. Read `gradle.properties`.

| Game | Java | Names in a profile |
|---|---|---|
| 1.20.5 to 1.21.x | 21 | Readable in the dev environment. Production on Fabric shows intermediary names; NeoForge shows Mojang's |
| 26.1 | 25 | The game ships unobfuscated. Check what a later version needs |

## Profiling

Use [spark](https://spark.lucko.me/docs). `/spark` is the server, `/sparkc` is
the client.

| Question | Command |
|---|---|
| What fills a tick | `/spark profiler start --timeout 60` |
| What causes lag spikes | `/spark tickmonitor --threshold-tick 50` to see them, then `/spark profiler start --only-ticks-over 100` |
| Who allocates | `/spark profiler start --alloc` |
| Tick time percentiles | `/spark tps`, or vanilla `/tick query` |
| What fills the heap | `/spark heapsummary` |
| Low FPS | `/sparkc profiler start`. If the render thread is mostly waiting on the driver, the GPU is the limit, so use RenderDoc or Nsight |
| Start-up, before commands exist | async-profiler as an agent in the Gradle run's `jvmArgs`: `-agentpath:/path/libasyncProfiler.so=start,event=wall,file=start.html` |
| The JVM and the game together | `/jfr start`, play, `/jfr stop` |

A spark profile uploads to a public link that shows mod names and server
settings. Add `--save-to-file` to keep it local.

Traps:

- **An average hides spikes.** Use `--only-ticks-over`, and compare the 95th
  percentile.
- **Single-player mixes both sides** on one heap. Judge a server change on a
  dedicated server.
- **On Windows spark uses its simpler Java sampler**, because async-profiler
  runs only on Linux and macOS. That sampler sees threads only at safepoints,
  so small hot methods can be blamed on a neighbour, and `--alloc` is not
  available. Profile on Linux when the answer matters.
- **New chunks swamp everything.** Generate the area first.
- **The profile names the vanilla caller.** Expand the tree, or use spark's
  "Sources" view, to see which mod the time belongs to.
- **Other mods change the answer.** Profile your mod alone, then in the real
  pack.

## A repeatable test

1. Copy the same world each time: fixed seed, chunks already generated, and a
   build that holds many of your blocks or entities. 500 machines show what
   one hides.
2. Start a dedicated server with fixed heap flags, and let it run a few
   minutes to warm up.
3. Run `/tick sprint 6000`, which runs ticks as fast as it can and reports
   the ms per tick. Repeat five times.
4. Swap the jar and repeat on a fresh copy of the world.

Cover behaviour with `@GameTest` before you start, because most of these
changes can break an edge case. Use JMH only for pure logic that runs without
the game.

## What to change on the server

1. **Do not tick.** Return `null` from `getTicker` on the client side, and
   whenever the block state has nothing to do. Otherwise return early while
   idle and wake on `neighborChanged` or an inventory change.
2. **Tick less often.** Every 20 ticks is enough for most scans. Offset by
   position, such as `(gameTime + pos.hashCode()) % 20 == 0`, so that they do
   not all land on the same tick.
3. **Never load a chunk by accident.** `getBlockState` in an unloaded chunk
   loads it on the server thread. Check `level.isLoaded(pos)` first. This is a
   common cause of spikes.
4. **Cache neighbour lookups.** `BlockCapabilityCache` on NeoForge,
   `BlockApiCache` on Fabric.
5. **Cache the recipe.** Use `RecipeManager.createCheck(type)`, or look again
   only when the inputs change.
6. **Shrink entity searches.** A tight `AABB`, a type filter, and a result
   kept for a few ticks.
7. **Allocate less in scans.** Reuse one `BlockPos.MutableBlockPos`. Call
   `.immutable()` before you store it, or the map is corrupted.
8. **Sync less.** Send only what changed, only to players tracking the chunk,
   and not every tick. `setChanged()` and `sendBlockUpdated` are different:
   the first marks for saving, the second sends to clients.
9. **Keep pathfinding and light changes rare.** Both spread across chunks.
10. **Cache `VoxelShape`s** in static fields. Do not build them in `getShape`.

**Only the server thread may touch the world.** Move pure maths or file work
to another thread, then return with `server.execute(...)`. Reading the level
off-thread is also unsafe, so copy what you need first.

## What to change on the client

- Bake static geometry into the block model. A block entity renderer runs
  every frame for every block.
- In a renderer: return early by distance, allocate nothing, and never look up
  a model or texture by name.
- Batch by `RenderType`. Each change of type can end a draw call.
- Compute tooltips and screen text when the data changes, not each frame.

## Mixins

- Hooking a hot method adds work to every call. Check the cheapest condition
  first.
- A cancellable `@Inject` allocates a `CallbackInfo` unless the JIT removes
  it. MixinExtras' `@ModifyExpressionValue` avoids it.
- Prefer `@WrapOperation` to `@Redirect`. Two redirects of one call crash the
  pack.
- Check whether Lithium, Sodium, FerriteCore or ModernFix already fixes the
  vanilla code. Test with them installed, since many packs include them.

## Flags for the player or server

Flags hide a slow mod; they do not fix it. Most start from G1 flags, which
suit a heap of a few GB. Try ZGC when there is memory and CPU to spare and GC
pauses are what people feel: on Java 21 that is
`-XX:+UseZGC -XX:+ZGenerational`, on Java 25 `-XX:+UseZGC` alone. Do not raise
`-Xmx` far past what the pack needs: with G1, pauses get longer.
