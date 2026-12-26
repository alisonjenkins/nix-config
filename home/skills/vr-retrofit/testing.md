# Testing without a headset

The user cannot be the test loop. Build this rig first. Then use the headset
for what only eyes can judge.

## The rig, cheapest first

1. **Fixed head from an environment variable** (yaw, pitch, roll, position).
   One saved frame per angle.
2. **Scripted head**: still, slow sweep, snap, nod. Same path every run.
3. **Simulated headset**: an OpenXR runtime such as Monado with its simulated
   device and no visible output. `XR_RUNTIME_JSON` names the runtime's manifest
   file, and a private `XDG_RUNTIME_DIR` keeps it away from the real session.
   Both the runtime and the game need the same one. It proves session start, swapchains and submission. Its
   frame timing is not a real headset's.
4. **Off-screen desktop**: a private headless compositor, so runs never take
   the user's screen, focus or controller.
5. **OpenXR validation layer**, if installed:
   `XR_ENABLE_API_LAYERS=XR_APILAYER_LUNARG_core_validation`. It finds wrong
   calls that a forgiving runtime accepts.
6. **More than one eye distance.** Test a small and a large one. Monado has
   `OXR_DEBUG_IPD_MM`. Log the value the game received.
7. **Telemetry**: one JSON line per frame with pose used, camera angles, mode,
   frame time and drops.

## Measure the eyes

Save left, right and colour of the same frame, and depth if the mode uses it.
On a plain virtual screen the two eyes must be identical: check that, then skip
to step 4. For the other modes, check in this order:

1. **Shift** between the eyes, by block matching. Near zero everywhere means
   flat, however clean it looks.
2. **Error** against the shift expected from depth, if you have depth.
3. **Holes** as a share of pixels.
4. **Flicker**: still head, still game, change between frames.
5. **Look at the pictures**, both eyes, full frame and crops at near objects.

## Prove the game is unharmed

- Replay the same recorded input with VR on and off. Compare game state byte
  for byte where you can: memory, camera matrices, positions.
- With the head turned and steering fixed, the game must follow the same path.
- With VR off, frames match a build without the VR code.

## Trust in the rig

These gave wrong answers in real work:

- **The feature was not running.** The flat window was up, head look had given
  up at load, or the hook had never fired. Log and assert that it ran, for
  every run.
- **The checker was biased.** Run it on identical eyes (must say zero) and on
  a known shift (must find it) before believing it.
- **Different scene or light.** Fix the save, place and time of day. A fault
  seen at noon may not show at night.
- **Two things changed, or another program used the GPU.** Run pairs back to
  back, and check GPU and CPU load before a speed test.
- **Software rendering.** Log the GPU name.
- **A time limit looked like a crash.** Tell the user when a run is bounded.

## Asking the user to look

1. Confirm the game, the viewer and the session are alive **now**. Processes
   started from a tool call can die when the call ends: run them as managed
   background jobs.
2. Say what changed (one thing), where to stand, and what to compare.
3. Ask one concrete question.
4. Record the answer in their words, with build id, mode and settings.

While the user is away, carry on with measured work and queue the question. A
measured pass is "headset verdict pending". A pass that conflicts with what the
user saw means the test is wrong: reproduce their fault in the rig first.
