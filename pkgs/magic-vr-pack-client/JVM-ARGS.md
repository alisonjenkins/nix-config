# Java settings

In Prism Launcher you only need to pick the right Java version. The pack sets the memory and the Java arguments itself, on import and on every update.

Everyone uses the same settings, from 8 GB PCs up.

## Security: Java 21.0.13.1 or newer is required

Use **Java 21.0.13.1 or newer**.
Older Java 21 builds are affected by CVE-2026-114938 ("Java2Shell").

The pack also sets this argument, as defence in depth:

```
-XX:-UseBASE64Intrinsics
```

Check your version with `java -version`.
In Prism, the Java tab shows the version of each detected JDK.

## Settings

| Setting | Value |
|---|---|
| Maximum memory | 5120 MiB |
| Minimum memory | 512 MiB |
| Java arguments | `-XX:-UseBASE64Intrinsics` |

- Do not add the ZGC flags from older versions of this page. ZGC needs more memory.
- Do not set the maximum to all of your RAM. The game uses 2 to 3 GB on top of it.

Peak memory for the whole game, measured on Linux at render distance 8 with Distant Horizons on and shaders off:

| Playing on | Old settings (10 GB, ZGC) | These settings |
|---|---|---|
| A server | 13.2 GB | 6.3 GB |
| Singleplayer | 14.0 GB | 8.0 GB |

- Shaders add about 0.5 GB.
- Singleplayer runs about 2 to 3 FPS lower than with the old settings (55 instead of 57), with longer pauses.
- Server play has the same average frame rate, but Java now pauses the game for up to 30 ms at a time. With the old settings those pauses were too short to notice.
- In VR a 30 ms pause can drop 2 to 3 frames at 90 Hz.
- Windows and VR have not been measured.

## PCs with 8 GB of RAM

1. Keep shaders off and limit the frame rate to 60.
2. Play on the server. Singleplayer needs more memory.
3. Close browsers and other apps.

Distant Horizons can stay on.

## Prism Launcher

1. Right-click the instance, then choose `Edit`.
2. Open `Settings`, then `Java`.
3. Pick a Java 21.0.13.1+ install under `Java installation`.
4. Check that `Maximum memory allocation` is 5120 MiB.

An update puts the pack's values back, so your own changes on this page last until the next update.

## CurseForge launcher

The CurseForge launcher does not read the pack's Java arguments.

1. Open Settings, then `Minecraft`.
2. Set `Maximum RAM` to 5120.
3. Under `Java settings`, set a Java 21.0.13.1+ install.
4. Paste `-XX:-UseBASE64Intrinsics` into `Additional Arguments`.

## If something goes wrong

- The game freezes or runs out of memory: raise the maximum memory by 1024 MiB.
- Blocks or items look wrong: set `mixin.perf.dynamic_resources=false` in `config/modernfix-mixins.properties`, and set the maximum memory to 6144 MiB. Then tell Alison which block it was. An update turns the option back on.
- A recipe, animation or distant terrain looks wrong: turn off the matching patch in `config/magicvrmemory.properties`, then restart. The README lists the patches.
