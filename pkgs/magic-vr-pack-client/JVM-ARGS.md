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
| Java arguments | `-XX:+UseZGC -XX:+ZGenerational -XX:-UseBASE64Intrinsics` |

- ZGC is the garbage collector: the part of Java that frees unused memory. It keeps its pauses very short, which matters most in VR. Distant Horizons shows a warning in chat if Java uses G1, the default, instead.
- Do not set the maximum to all of your RAM. The game uses 2 to 3 GB on top of it.

The memory use of these settings is being measured again, because the garbage collector changed.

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
4. Paste `-XX:+UseZGC -XX:+ZGenerational -XX:-UseBASE64Intrinsics` into `Additional Arguments`.

## If something goes wrong

- The game freezes or runs out of memory: raise the maximum memory by 1024 MiB.
- Blocks or items look wrong: set `mixin.perf.dynamic_resources=false` in `config/modernfix-mixins.properties`, and set the maximum memory to 6144 MiB. Then tell Alison which block it was. An update turns the option back on.
- A recipe, animation or distant terrain looks wrong: turn off the matching patch in `config/magicvrmemory.properties`, then restart. The README lists the patches.
