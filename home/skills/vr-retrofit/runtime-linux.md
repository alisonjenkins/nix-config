# Runtimes and launching on Linux

Machine details (paths, devices, driver versions) go in the project's notes,
not here. Check versions: this area moves fast.

## OpenXR or an overlay

- **You own the renderer** (recomp, emulator, engine source): OpenXR in the
  game. A quad layer for a screen, a projection layer for in-world.
- **Closed game**: a small hook that publishes frames through shared memory,
  and a separate viewer that talks to the headset. A viewer crash then does not
  take the game down, and you can restart it during play.

For shared frames, use an atomic frame counter, check sizes, and handle the
file shrinking (`SIGBUS`) and the hook unloading.

## The OpenXR frame loop

- Each frame: `xrWaitFrame`, `xrBeginFrame`, draw, `xrEndFrame`. The wait may
  run on another thread, but only one at a time.
- Use the predicted display time from the wait for `xrLocateViews` and for
  `xrEndFrame`.
- When `shouldRender` is false, skip the drawing but keep the loop going, with
  no layers.
- Eye poses and angles can change every frame. Read them each time, and only
  when the valid flags are set. Without the tracked flags they are a guess.
- **Colour:** the runtime blends in linear light. Give an sRGB picture an sRGB
  swapchain format. Any other format is read as linear, and looks wrong.
- **Recentre:** on `XrEventDataReferenceSpaceChangePending`, use the new origin
  for times at or after `changeTime`. Frames already started keep the old one.
- A quad layer is sized in metres and seen from the front only. Two quads, one
  per eye through `eyeVisibility`, make a stereo screen.

## Starting

- The headset session must be up before an OpenXR game starts, or the game
  must retry. If it fails, fall back to the window and log why.
- The active runtime is chosen per user and per word size. A 32-bit game needs
  a 32-bit runtime entry.
- Missing libraries often appear as a generic runtime error, such as SteamVR
  "Shared Lib Not Found (102)". Run `ldd` on the client library, or start
  inside the Steam runtime. A container may not see `/tmp`.
- For controllers, start the game **from Steam** (as a non-Steam game if
  needed, and tick "Include in VR Library"). Steam Input may not apply its
  layout otherwise. Check that the game has focus.
- Launch scripts can rewrite the game's settings: compare before and after.

## Overlays

- For a stereo screen, put both eyes side by side in one picture and set
  `VROverlayFlags_SideBySide_Parallel` (left picture on the left).
- Reuse one GPU image with `SetOverlayTexture`. `SetOverlayRaw` every frame
  used up shared objects until the compositor flickered and died.
- Write opaque pixels for a full-screen picture. A HUD on its own overlay needs
  its alpha kept, or its empty parts cover the scene.
- After a compositor crash, restart it fully before testing again. A half
  restarted one gives new errors that are not yours.

## Before the first GPU run

Review the graphics code first: a bad barrier can hang the whole desktop.
Check barriers and layouts, stale image views after a resize, lifetime on
unload, and hooks firing in replays or loading screens. Run validation layers.

## Installing a build

1. Loader, dependencies and mod move as one set. Match the ABI version, and
   rebuild every mod when it changes.
2. Combine finished branches before installing, and record the commit.
3. Recompile checked-in shader binaries when their source changes.
4. Get the user's yes, keep a backup, and test the undo.
5. Never overwrite a running program: write a new file, then `mv` it over.
