# JVM arguments

Launcher pack formats carry no JVM arguments.
Set them in your launcher after import.
Prism Launcher 12.0.0 resets them when you update the pack, so set them again after each update.

## Security: Java 21.0.13.1 or newer is required

Use **Java 21.0.13.1 or newer**.
Older Java 21 builds are affected by CVE-2026-114938 ("Java2Shell").

Also add this flag, as defence in depth:

```
-XX:-UseBASE64Intrinsics
```

Check your version with `java -version`.
In Prism, the Java tab shows the version of each detected JDK.

## Memory

- Minimum: 8 GiB (8192 MiB) heap.
- Recommended: 10 GiB (10240 MiB) heap.
- Prism sets 10240 MiB itself on a fresh import, capped at 90% of your RAM.
- On a 16 GiB machine, use 8 GiB and close other apps.
- On an 8 GB machine, follow [PCs with 8 GB of RAM](#pcs-with-8-gb-of-ram) instead of the rest of this page.
- Set memory in the launcher, not with `-Xmx` in the arguments below.

## Arguments

Paste this line into your launcher:

```
-XX:+UseZGC -XX:+ZGenerational -XX:-UseBASE64Intrinsics
```

- ZGC keeps GC pauses short. Distant Horizons and VR both stutter on G1.
- On Java 24, `-XX:+ZGenerational` only prints a deprecation warning.
- On Java 25 and newer, drop `-XX:+ZGenerational`.

## PCs with 8 GB of RAM

Use these settings in place of the memory and arguments above.
You still need Java 21.0.13.1 or newer.

The game uses more than 2 GB on top of the heap you set.
Prism's automatic setting is about 7.2 GB on an 8 GB machine, which leaves nothing for the rest of the game or for Windows.

1. Set the maximum memory to **3584 MiB**.
2. Use this line as the Java arguments, without the ZGC flags, which need more memory:

   ```
   -XX:-UseBASE64Intrinsics -Dmodernfix.config.mixin.perf.dynamic_resources=true
   ```

3. Keep shaders off and limit the frame rate to 60.
4. Play on the server. Singleplayer needs more memory.
5. Close browsers and other apps.

The `dynamic_resources` option makes ModernFix load block models only when they are needed.
Distant Horizons can stay on. It was on in all the runs in the table below.

If something goes wrong:

- The game freezes or runs out of memory: set the maximum memory to 4096 MiB.
- Blocks or items look wrong: remove the `-Dmodernfix` argument and set the maximum memory to 5120 MiB. At 4096 MiB or less, the game runs badly or crashes without it.

Highest total memory use, measured with client 0.2.13 on Linux in 12-minute multiplayer runs:

| Heap | Without `dynamic_resources` | With it | Whole game |
|---|---|---|---|
| 6 GiB | Fine | Not tested | 8.4 GB |
| 5 GiB | Fine | Not tested | 7.4 GB |
| 4 GiB | Unplayable | Fine | 6.3 GB |
| 3.5 GiB | Crashes | Just about comfortable | 5.8 GB |
| 3 GiB | Not tested | Marginal | 5.3 GB |

Windows, VR, large bases and long sessions are not tested.

## Prism Launcher

1. Right-click the instance, then choose `Edit`.
2. Open `Settings`, then `Java`.
3. Pick a Java 21.0.13.1+ install under `Java installation`.
4. Tick `Java arguments` and paste the ZGC line from [Arguments](#arguments), or the line for [8 GB PCs](#pcs-with-8-gb-of-ram).
5. Under `Memory`, check `Maximum memory allocation` is 10240 MiB (8192 at least), or 3584 MiB on an 8 GB PC.

## CurseForge launcher

1. Open Settings, then `Minecraft`.
2. Set `Maximum RAM` to 10240 (8192 at least), or 3584 on an 8 GB PC.
3. Under `Java settings`, set a Java 21.0.13.1+ install.
4. Paste the ZGC line from [Arguments](#arguments), or the line for [8 GB PCs](#pcs-with-8-gb-of-ram), into `Additional Arguments`.

## Check it worked

Load a world and press `F3`.
The right-hand column should show `ZGC`, unless you use the settings for 8 GB PCs.
