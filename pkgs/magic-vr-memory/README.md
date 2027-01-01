# magic-vr-memory

A NeoForge mod that lowers the memory use of the magic-vr-pack client and server.
It frees or shares data that the game and its mods hold more than once.
It changes no other mod's jar. Players should see no difference, except for one fix:
`divinationRodOutline` brings back the block outline of Occultism's divination rod.

## On a dedicated server

A server loads only the patches for code that it shares with the client: `lazyResourcePaths`,
`faceKeys`, `pathChars`, `densitySums`, `splinePoints`, `fluidHooks`, `fluidHorizontal`,
`templatePositions`, `namespacedRules`, `owoDerivedMaps`, `owoSkipWrapper` and `woodcutterRecipes`.
It keeps its own heap limit. The mod adds no blocks, items or network messages, so clients
can join with or without it.

## Turn a patch off

Every patch is on by default. If something looks wrong, turn patches off one at a time.

- In `config/magicvrmemory.properties` (create the file): `dhLight=false`
- Or as a JVM argument, which wins over the file: `-Dmagicvrmemory.dhLight=false`

## Patches

| Switch | Applies to | What it does |
|---|---|---|
| `spriteMips` | Minecraft | Frees the smaller mip levels of static sprites in system RAM once they are on the GPU. |
| `samplerNames` | Minecraft | Builds the texture slot names once instead of for every draw. |
| `mixinTrees` | Mixin | Drops the class trees of mixins that have finished applying. Runs at the title screen. |
| `scanData` | NeoForge | Clears the per-mod class lists after loading. Annotations stay, because JEI reads them again. Runs at the title screen. |
| `lazyResourcePaths` | NeoForge | Keeps a resource's name instead of a resolved path, and resolves it on open. |
| `blockStateShapes` | MoreCulling | Shares equal culling shapes between block states. |
| `lazyCullingShapes` | MoreCulling | Works out a block state's culling shapes when it is first drawn. MoreCulling does it for every state in the game before the title screen. |
| `lazyBackpackShapes` | Sophisticated Backpacks | Works out a placed backpack's outline when a player first points at it. The mod does it for every facing and upgrade of each backpack before the title screen. The outline is the same. |
| `dhLight` | Distant Horizons | Starts each lighting stack small and lets it grow. |
| `dhTextureCache` | Distant Horizons | Drops a block's cached texture once the block is registered. |
| `dhChunkHash` | Distant Horizons | Hashes a chunk position without creating temporary objects. The result is the same. |
| `dhQuadSort` | Distant Horizons | Sorts the quads of a distant chunk in arrays that each builder thread keeps. The order is the same. |
| `dhQuadReuse` | Distant Horizons | Reuses the quads that were merged into a neighbour, up to 32768 for each builder thread. |
| `dhColumnSort` | Distant Horizons | Keeps the two comparators and two swappers of a column list instead of creating them for every column. |
| `faceKeys` | Minecraft, MoreCulling | Looks up whether a block face is hidden, or lets a fluid through, without creating a key for every check. The cached answers are the same. |
| `pathChars` | Minecraft | Accepts the usual characters of a file path before asking the hooks that Iris and FTB Library add for every character. The hooks still decide on any other character. |
| `ftbMapGrids` | FTB Chunks | Reuses the three colour grids it fills for every map region. Each grid is emptied first, so the map looks the same. |
| `ftbColors` | FTB Library | Reuses the last few thousand colours on each thread instead of creating one per map pixel. The colours are the same. |
| `dhColumnViews` | Distant Horizons | Keeps returned column views on their own thread first, so returning one creates nothing. |
| `dhTintPos` | Distant Horizons | Reuses the block position it passes to its colour lookup. |
| `densitySums` | Minecraft | Reuses the number array that world generation needs each time it adds two noise values together. |
| `splinePoints` | Minecraft | Reuses the wrapper that world generation puts around a chunk for every height curve it reads. |
| `fluidHooks` | YUNG's API, Iron's Spells | Asks these mods about a generated block only when it is water or lava, the only blocks they change. |
| `fluidHorizontal` | Minecraft | Walks the four horizontal sides of water and lava by index instead of creating an iterator for each walk. The sides come in the same order. |
| `templatePositions` | Minecraft | Shares equal block positions between loaded structure templates. |
| `namespacedRules` | TerraBlender | Stops the surface rule for each block from creating a lambda, by letting the rule itself answer the question. |
| `geckoDedup` | GeckoLib | Shares equal animation keyframes. |
| `jeiLazyStacks` | JEI | Builds anvil and grindstone output stacks when they are read. |
| `jeiPatchPool` | JEI | Shares equal item component patches. |
| `jeiStartCache` | JEI | Clears a start-up cache once JEI has started. |
| `jeiFocusLists` | JEI | Trims the lists behind linked recipe slots. |
| `owoDerivedMaps` | owo-lib | Creates the derived component map only for items that use one. |
| `owoSkipWrapper` | owo-lib | Leaves out the wrapper around an item's components when the item derives none. |
| `woodcutterRecipes` | Hexerei | Gives Hexerei only the wooden crafting recipes when it builds its woodcutter recipes. It searches the list again for every kind of plank, so a full list delays the start of a world. The result is the same. |
| `amalgamModels` | Amalgam Lib | Gives Amalgam Lib its decoration models directly. Without it, the mod goes through every model in the game to find them, which loads them all before the title screen. ModernFix doesn't list decoration models, so it still finds none, and decorations show as pink and black cubes. Works with the Amalgam Lib version named in `default.nix`. With any other version the game still starts, without this fix, and logs one warning. |
| `divinationRodOutline` | Occultism | Outlines the block a divination rod finds for 10 seconds, through walls. With Theurgy installed, Occultism only sends a particle towards it. The particle still appears. This is a fix, not a memory saving. |
| `kubejsWebIdle` | KubeJS | Makes its local web page wait 10 ms between checks for a visitor. Without it, the checks keep one CPU core busy. |
| `softHeap` | Java (ZGC only) | Raises `SoftMaxHeapSize` to 1 GiB under the maximum while a singleplayer world runs, then puts it back. Singleplayer keeps more in memory than the pack's limit for servers. |
| `softHeapByRam` | Java (ZGC only) | Raises `SoftMaxHeapSize` when the game starts, on a PC with 16 GB of RAM or more, so Java collects garbage less often. 16 GB (reports at least 15 GiB): 4.5 GiB. 24 GB and up (at least 23 GiB): 6 GiB. Less RAM keeps the pack's 3.5 GiB, and any other limit was set by hand and stays. Never closer than 1 GiB to the maximum. |

A patch for a mod that isn't installed is skipped. So is one whose target changed in a mod
update: it then saves nothing, without an error. After updating one of these mods, check
the log for lines from `magicvrmemory`.

## Build

```bash
nix build .#magic-vr-memory
```

The build compiles against `stubs/`, which holds Minecraft and NeoForge signatures with no
code in them. The real client jars contain Mojang's code, so they must not reach the binary
cache.

## After an Amalgam Lib update

The build stops when the pack has another Amalgam Lib version than the one `amalgamModels` was
tested with. Its licence does not allow sharing the jar, so the build can't check it.

1. Read `AmalgamClient.wrapModels` in the new jar with `javap -p -c`. It should call `Map.forEach`
   once, and keep `standalone` models whose path starts with `amalgam/`. `registerModels` should
   register one for each `.json` file in `models/amalgam`. If not, change `AmalgamModelsPatch`.
2. Set the new version in `AmalgamModels.TESTED_VERSION` and `testedAmalgamLib` in `default.nix`.
3. Start the client, place a few decorations, and compare them with `-Dmagicvrmemory.amalgamModels=false`.

## After a Minecraft or NeoForge update

The build can't tell when a stub no longer matches the real game. Check it by hand, with a
JDK 21 on `PATH` and `CP` set to the classpath of an installed client: its libraries,
including `neoforge-*-client.jar` and the `*-srg.jar`, and the pack's mod jars.

1. Compare the stubs with the real classes. It should report `mismatches=0`.

   ```bash
   python3 -I check-stubs.py --real "$CP"
   ```

2. Compile `src/main/java` and `src/test/java` against `CP`, and run `MinecraftTest`,
   `ShapePoolTest` and `FaceKeyTest`. They need Minecraft classes, so the build does not run them.

   ```bash
   mkdir -p build/dev build/tmp
   javac --release 21 -proc:none -d build/dev -cp "$CP" $(find src/main/java src/test/java -name '*.java')
   java --add-opens java.base/java.lang.invoke=ALL-UNNAMED \
     --add-opens java.base/java.util.jar=ALL-UNNAMED \
     -Dmagicvrmemory.testJar=<any mod jar> -cp "build/dev:$CP" \
     magicvrmemory.test.MinecraftTest build/tmp
   java -Xmx1500m -cp "build/dev:$CP" magicvrmemory.test.ShapePoolTest
   java -cp "build/dev:$CP" magicvrmemory.test.FaceKeyTest
   ```

3. Start the client and look for `magicvrmemory` warnings in `logs/latest.log`.
