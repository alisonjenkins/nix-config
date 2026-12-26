# Symptoms

Do the first check before changing code. "Seen" means it was the cause in a
real retrofit. "Suspected" means it was never proven. "Also" is a known cause
that we have not met ourselves.

| The user says | First check | Causes |
|---|---|---|
| Two of everything, or eye strain | The double-vision steps below | Seen: depth not aligned with colour, together with too much shift (both were fixed in one build, so their shares are unknown). Also: swapped eyes, HUD warped with the scene |
| No depth, looks flat | Measure left/right shift | Seen: same picture in both eyes; shift of 1 to 2 px where tens were expected. Also: strength capped too low |
| The world tilts when I tilt my head | Roll stamped on the frame against roll drawn | Seen: head roll stamped on a level picture |
| Steering or aim follows my head | Game camera angle with the head turned | Seen: turned matrix not restored |
| The reticle is above or beside the hits | Wall test, single shots | Seen: scene pitch correction missing from the HUD |
| Bursts drift from the reticle | Single shot against burst | Suspected: recoil in screen units, scaled by the wider view |
| Coloured or see-through edges | Alpha of the filled pixels | Seen: holes written with alpha 0 |
| Haze round people or cars | Crops of both eyes at a near object | Seen: hole filling |
| Blurry | Pixels per degree | Seen: picture spread over too wide a view |
| Shimmer | Camera cuts per second, then pixels per degree, then features off one at a time | Suspected: too few pixels per degree, or wrong motion data for the turned camera. Camera cuts every frame are a real fault to fix, but stopping them did not cure the one case seen, which is not solved |
| Black edges | Drawn field of view against the headset's | Also: view too narrow, or the picture placed at the wrong angle |
| The picture is off to one side | Eye offsets and the recentre pose | Also: off-centre projection ignored, or a stale recentre |
| Holes when I turn | Sweep a fake head | Also: the game culls to its own view |
| A menu, scope or weapon wheel is broken | Camera swaps per second | Seen: head look fighting the game's camera |
| Flicker, bad frame rate, then a compositor error | Shared objects over time | Seen: a new image for every frame |
| Nothing in the headset | Are the viewer and session alive now? | Seen: the process died with the shell call; the session was not up first |
| Too dark, or washed out | Same frame flat and in the headset | Also: colour space applied twice or not at all ([format](runtime-linux.md#the-openxr-frame-loop)); tap point before tone mapping |
| One eye differs: glow, shadow, ghost trail | Swap which eye is drawn first | Also: effect or temporal history shared between the eyes |
| Feels sick | Head still, then game still: which one does it? | Also: uneven frame rate, lag behind the head, or the game moving the camera ([motion sickness](camera-and-hud.md#motion-sickness)) |

## Double vision, step by step

Stop at the first step that fails.

1. **Look at the source picture on a monitor.** Already double there? The fault
   is in the game or the tap point, such as ghosting from temporal effects.
2. **Same picture to both eyes.** Still double? The fault is in placement or
   the runtime, not in the depth.
3. **Left eye red, right eye blue.** Ask which colour each eye sees. This finds
   swapped or shared eyes.
4. **Close one eye.** Still double? That eye's own picture is wrong.
5. **Zero shift on the subject.** Still double there? Suspect alignment, not
   strength.
6. **Overlay depth edges on the colour picture**, left, centre and right.
   Look for black bars and size mismatch.
7. **Only now lower the shift** and set convergence.

Shrinking the shift first can hide an alignment fault and leaves a flat
picture.
