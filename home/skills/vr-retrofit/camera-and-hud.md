# Camera, HUD and aim

## Head look

- Read the game's camera, make a turned copy, draw with the copy, and put the
  original back before the next game step. Steering and aim that read the
  turned one will follow the headset: one build steered 56° off this way.
- Check both sides: game camera 0° off, drawn view off by exactly the head
  angle.
- Apply the turn relative to the original each frame. Adding to last frame's
  result stacks and spins.
- Confirm signs with one question each: yaw, pitch, roll. A wrong guess is
  cheap to fix and unpleasant to wear.
- **Roll:** if the game camera does not roll, stamp the frame with zero roll.
  The picture then stays level and the headset tilts the view over it. Stamp
  the head's roll on a level frame and the whole world tilts with the head.
- The game culls to its own view. Widen culling, then sweep a fake head 90°
  each way and look for holes.
- Offer recentre. Start from the head's yaw when gameplay begins. The runtime
  can recentre too: handle its event
  ([runtime-linux.md](runtime-linux.md#the-openxr-frame-loop)).

## Give the screen back

The game has other cameras: cutscenes, scopes, weapon wheels, photo modes,
menus. A head-look camera that holds on will fight them.

- Detect them and release. Count camera changes per second during each: tens
  of swaps while one button is held means a fight.
- Do nothing until gameplay has been ready for a steady moment. Creating
  cameras during loading fails, and may give up for the whole session: retry.
- Attach a script camera once, then only update it. Attaching each frame marks
  a camera cut every frame, and temporal upscalers throw their history away.

## HUD and menus

- Leave menus on a flat screen.
- Put the HUD on its own layer at a fixed, comfortable distance. Warped with
  the scene it doubles, or sinks into walls. Start at 1.25 to 2.5 m, where most
  headsets focus, and keep things the user reads beyond 1 m.
- Do not glue status panels and menus to the head. Let them follow the body, or
  catch up slowly once the head has turned far enough. Keep them level with the
  eyes or a little below.
- **The reticle is the exception.** It must stay on the aim direction with no
  lag.
- Any correction applied to the scene (pitch bias, crop, wider view) must also
  be applied to the HUD, or the reticle is wrong. One missing pitch correction
  put the reticle about 5° above the hits.

## Aim

- Test it: fire at a wall, find the hit, and compare its angle with the
  reticle's. Repeat at two distances, with the head turned, and in a burst.
- Recoil or spread set in screen units grows with a wider view. Compare single
  shots with bursts before blaming the reticle.
- A first-person weapon follows the body unless you move it too. Say so when
  you offer first-person head look.

## Motion sickness

The eyes see movement that the body does not feel. A flat game does this all
the time, so plan for it before head look and in-world.

- **The head must always win.** Never freeze or lag the drawn view while the
  head moves. Hold a steady frame rate before adding features.
- Avoid camera motion the user did not start, above all up and down.
- Keep speed changes short and rare. A steady speed is easier than a slow ramp.
- Offer snap turning, and make smooth turning a choice.
- Offer a vignette that darkens the edges while the game moves the user.
- Offer presets from comfortable to full, and support sitting down.
- Our own advice, not from a document: in-world, turn off camera shake, head
  bob and motion blur, and show cutscenes on the virtual screen.

People differ a lot. One user feeling fine does not make a mode comfortable.
If the user feels sick, stop the test: do not ask them to push through.
