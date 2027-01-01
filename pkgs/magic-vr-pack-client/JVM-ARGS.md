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
| Maximum memory | 7168 MiB |
| Minimum memory | 512 MiB |
| Java arguments | `-XX:+UseZGC -XX:+ZGenerational -XX:SoftMaxHeapSize=3584m -XX:ZUncommitDelay=30 -XX:-UseBASE64Intrinsics` |

- ZGC is the garbage collector: the part of Java that frees unused memory. It keeps its pauses very short, which matters most in VR. Distant Horizons shows a warning in chat if Java uses G1, the default, instead.
- `SoftMaxHeapSize` is the size Java tries to stay under. The setting is 3.5 GB, which suits a PC with 8 GB of RAM.
- On a PC with 16 GB of RAM or more, the pack raises that limit when the game starts, so Java cleans up less often. The limit becomes 4.5 GB with 16 GB of RAM, and 6 GB with 24 GB or more. PCs with less than 16 GB keep 3.5 GB. So does a 16 GB PC that reports less than 15 GB, for example because its graphics chip reserves some. If you set a different limit yourself, the pack keeps yours. To keep 3.5 GB, set `softHeapByRam=false` in `config/magicvrmemory.properties`.
- In singleplayer the limit is 6 GB on every PC while the world is open, because your PC also runs the world. It goes back when you leave.
- `ZUncommitDelay` makes Java give unused memory back after 30 seconds. The default is 5 minutes.

Measured on Linux, for the whole game, at render distance 8 with Distant Horizons on:

| Playing on | Highest | Typical |
|---|---|---|
| Server | 7.0 GB, while joining | 6.1 GB |
| Server, with the 4.5 GB limit | 8.3 GB | 7.6 GB |
| Server, with shaders | 6.8 GB, while joining | 6.0 GB |
| Singleplayer | 10.4 GB | 9.6 GB |

The other two server rows use the 3.5 GB limit. The 6 GB limit has not been measured on a server; expect roughly 1.5 GB more than the 4.5 GB row, so about 10 GB at the highest.

Windows, macOS and VR have not been measured.

## PCs with 8 GB of RAM

1. Keep shaders off and limit the frame rate to 60.
2. Play on the server. Singleplayer needs more than 8 GB.
3. Close browsers and other apps.
4. If Prism says "Low free memory", close more apps, then choose `Yes`. Prism compares your free memory with the 7 GB maximum, and playing on a server uses about half of that maximum.

Distant Horizons can stay on.

The game leaves about 1 GB for Windows, so expect some slowdowns when Windows moves memory to disk.

## Prism Launcher

1. Right-click the instance, then choose `Edit`.
2. Open `Settings`, then `Java`.
3. Pick a Java 21.0.13.1+ install under `Java installation`.
4. Check that `Maximum memory allocation` is 7168 MiB.

An update puts the pack's values back, so your own changes on this page last until the next update.

## CurseForge launcher

The CurseForge launcher does not read the pack's Java arguments.

1. Open Settings, then `Minecraft`.
2. Set `Maximum RAM` to 7168. If you only play on the server, 5120 also works.
3. Under `Java settings`, set a Java 21.0.13.1+ install.
4. Paste `-XX:+UseZGC -XX:+ZGenerational -XX:SoftMaxHeapSize=3584m -XX:ZUncommitDelay=30 -XX:-UseBASE64Intrinsics` into `Additional Arguments`.

## If something goes wrong

- The game freezes or runs out of memory: raise the maximum memory by 1024 MiB.
- Blocks or items look wrong: set `mixin.perf.dynamic_resources=false` in `config/modernfix-mixins.properties`, raise the maximum memory by 1024 MiB, and change `SoftMaxHeapSize` to `4608m`. Then tell Alison which block it was. An update turns the option back on.
- A recipe, animation or distant terrain looks wrong: turn off the matching patch in `config/magicvrmemory.properties`, then restart. The README lists the patches.
