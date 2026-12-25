# Sources

Read on 2026-12-25. Check the live page before relying on a detail: this area
moves fast. Anything in the skill that is not from here came from real
retrofits, or is marked as our own advice.

| Topic | Page |
|---|---|
| Frame loop, views, layers, recentre, colour | [OpenXR 1.1 reference](https://registry.khronos.org/OpenXR/specs/1.1/man/html/): `xrWaitFrame`, `xrEndFrame`, `xrLocateViews`, `XrCompositionLayerProjectionView`, `XrCompositionLayerQuad`, `XrEventDataReferenceSpaceChangePending`, `XrSwapchain` |
| Depth sent to the runtime | `XrCompositionLayerDepthInfoKHR`, same place |
| Reprojection and motion data in SteamVR | [Valve](https://partner.steamgames.com/doc/steamhardware/steamframe/reprojection) |
| Overlay flags, eye distance property and event | [openvr.h](https://github.com/ValveSoftware/openvr/blob/master/headers/openvr.h) |
| Drawing both eyes in turn, and what breaks | [UEVR](https://github.com/praydog/UEVR) |
| Simulated runtime, validation layer | [Monado](https://monado.freedesktop.org/getting-started.html) |
| Movement, turning, vignette | [Meta](https://developers.meta.com/horizon/design/locomotion-comfort-usability/) |
| HUD distance, head-locked panels, camera motion | [Microsoft](https://learn.microsoft.com/windows/mixed-reality/design/comfort) |
