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
| Adapting a flat game: what was kept and rebuilt | [Resident Evil 4 port](https://developers.meta.com/horizon/blog/rebuilding-resident-evil-4-what-it-took-to-bring-capcoms-classic-to-oculus-quest-2/) |
| Third-person cameras and scale | [Chronos](https://developers.meta.com/horizon/blog/third-person-adventuring-in-chronos/), [Lucky's Tale](https://gamedeveloper.com/design/how-happy-accidents-made-oculus-platformer-i-lucky-s-tale-i-possible) (2014), [Theseus](https://gamedeveloper.com/design/the-labors-of-theseus-how-we-designed-a-3rd-person-vr-experience) (2017) |
| Head in walls, ghost hands, spatial sound | [Modern VR design patterns](https://developers.meta.com/horizon/blog/lessons-from-the-frontlines-modern-vr-design-patterns/) (2017) |
| First minutes, height, grip options | [Seven design decisions](https://developers.meta.com/horizon/resources/seven-design-decisions/) |
| Hands | [Meta hands](https://developers.meta.com/horizon/design/hands-best-practices/) |
| Accessibility, targets, captions | [Meta checklist](https://developers.meta.com/horizon/design/accessibility-checklist/), [Meta guidance](https://developers.meta.com/horizon/design/accessibility/), [W3C XR needs](https://www.w3.org/TR/xaur/), [Owlchemy Labs](https://unity.com/blog/games/accessible-vr-game-design-tips-from-owlchemy-labs) |
