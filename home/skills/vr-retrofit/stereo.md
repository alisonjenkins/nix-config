# Getting two eyes

## Questions that pick the route

| Question | If yes |
|---|---|
| Can the same frame's draw commands be submitted twice, with a different view each time? | Draw twice. Best picture, no holes. |
| Is there a depth buffer for the same picture as the colour? | Depth reprojection: one extra pass. Good for a screen; holes near close objects. |
| Neither? | Same picture to both eyes: a virtual screen with no depth. Ship it, and say it is flat. |

Probe the first question before designing around it: a small hook that
rewrites the view matrix for the second submit, plus a saved picture, answers
it in an afternoon. A recomp or emulator often can (replay the display list).
A game that records one frame and moves its state on often cannot.

## Eye distance

It differs from person to person, so never hard-code an average.

- Read it from the runtime: the distance between the two eye positions from
  `xrLocateViews`, or `Prop_UserIpdMeters_Float` in OpenVR. Read it again
  while running, because the user can move the lens slider (OpenVR sends
  `VREvent_IpdChanged`).
- The headset reports its lens setting, which may not match the user's eyes.
  Offer a setting to override it.
- If nothing reports it, start low (about 50 mm) and let the user raise it.
  Too low gives less depth. Too high can strain the eyes.
- Convert it to game units with the scale you wrote down.

## Drawing twice

- Offset each eye by half the eye distance, in game units, along the camera's
  right axis. Change every place the view is used, including any copy the
  effects read (flames, markers), or those parts stay flat.
- That offset suits a stereo screen. **In-world needs the runtime's own view
  for each eye**: take position and the four field-of-view angles from
  `xrLocateViews` and build an off-centre projection. The left, right, up and
  down angles are usually unequal, so one centred projection for both eyes
  gives double vision. Use each view's full pose, turn as well as position:
  do not assume both eyes face the same way.
- **Submit the pose and angles you drew with.** They match the runtime's view
  only if you drew from all of it. Drawn level, stamp it level
  ([roll](camera-and-hud.md#head-look)). OpenXR takes a pose per eye. OpenVR
  takes the headset pose, not the eye pose.
- **On a stereo screen, set convergence by sliding each picture sideways** or
  with an off-centre projection. Never turn the two cameras inward: that adds
  vertical differences the eyes cannot join.
- **Clear or copy the target between eyes.** Transparent light is added to
  what is there, so a second submit doubles it.
- Check that game state is unchanged: the second submit must not advance
  timers, counters or random numbers. Both eyes must show the same moment.
- **Give each eye its own history** for temporal anti-aliasing, upscalers and
  motion blur. Shared history ghosts. If you cannot split it, turn the effect
  off.
- An effect in only one eye is a fault too. Check bloom, vignette, reflections
  and level of detail in both. Effects that turn screen positions back into
  world positions need that eye's own matrix.
- **Drawing one eye per game frame is the last resort.** The world moves
  between the eyes, and it makes many people sick.
- It costs one more full draw. Measure it at the final resolution and MSAA.

## Depth reprojection

Each eye's pixel fetches colour from a shifted position:

    shift_px = k / view_depth - k / convergence      (each eye)
    left_to_right_px = 2 * shift_px                  (what a check measures)
    k = (eye_distance / 2) / tan(horizontal_fov / 2) * width / 2

- `eye_distance`, `view_depth` and `convergence` use the same game units.
- Positive means nearer than the screen: the object moves right in the left
  eye's picture and left in the right eye's.
- `convergence` is the depth that sits on the screen. It is for a stereo screen
  only. In-world, use the runtime's views and leave that term out.
- **Gather, do not scatter**: for each output pixel, search the row for the
  source that lands on it. The nearest surface wins.
- Fill holes from the far side (background), never by stretching the near
  object. Write every output pixel with alpha 1: a hole left at alpha 0 shows
  whatever is behind the overlay.
- Cap the shift, so one bad depth value cannot smear the picture.
- Limit: glass, smoke and reflections have one depth per pixel and will be
  wrong. Say so.

### Where to tap in

- Take colour **after** upscaling and tone mapping. Before the upscaler the
  picture is jittered and dark, and the upscaler overwrites your work.
- Take the scene **without the HUD** if the game exposes it. Frame-generation
  inputs often carry it with near, far, field of view and camera. That hook
  may only run while frame generation is on: check, and log when it is not.
- Start with a probe that only logs. Then save real frames, prototype the
  warp on them offline, time it on the GPU alone, show one still pair in the
  headset, and only then go live.

### Depth faults that look like taste

- **Decode the depth format from captured frames**, never from what the engine
  usually does: reversed or not, infinite far plane, near value. Check it
  against an object whose distance you know.
- **Line depth up with colour.** They can differ in size, and black bars may
  be in one and not the other. Depth stretched over the bars moved it up to
  20 px off, and each eye alone still looked fine. Overlay depth edges on the
  colour picture at the left, centre and right.
- Field of view changes by scene. Read it every frame.

## Comfort: only after alignment is proven

- Pick a convergence distance: things there have zero shift and sit on the
  screen. Following the central subject works, if it is smoothed and snaps on
  a camera cut.
- Cap the shift for near things (in front of the screen) harder than for far
  things. One build used 4 px near and 6 px far per eye on a wide screen. That
  is an example, not a target: work in degrees for your screen size.
- **On a stereo screen, never separate far things by more than the user's eye
  distance** ([read it, do not assume it](#eye-distance)). Measure the total
  gap on the screen, left picture to right picture, and stay a little under.
  Beyond that the eyes must turn outward, which hurts. A bigger screen needs a
  smaller shift in pixels.
- Too weak is also a fault. If the user reports no depth, measure the shift
  before raising the strength.

## Prove it

Save both eyes from one frame and match blocks between them. Compare the shift
found with `left_to_right_px`, caps included. Forgetting the factor of two or the
convergence term makes a correct picture fail. A good run: median error 0.1 px,
every block within 1 px, under 1% holes. View crops of **both** eyes around a
near object. See [testing.md](testing.md#measure-the-eyes).
