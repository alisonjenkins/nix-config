# Picture quality and speed

## Blurry: count pixels per degree first

Sharpening, mip bias and upscaler presets cannot add detail that was never
drawn. At the centre of the view:

    pixels_per_degree = (width / 2) / tan(horizontal_fov / 2) * 0.01745

Compare the game with the headset's panel at the same spot.

- A view wide enough to surround the user cuts this to about a third of the
  same picture on a virtual screen. A 110° view of a 1440-line frame looked
  soft, and flickered more than larger outputs did.
- Check whether the field of view you set is vertical or horizontal.
- A 3:2 or 4:3 output wastes fewer pixels than 16:9 when filling an eye.
- Levers in order: output size, narrower view (black edges return), then
  upscaler quality, then sharpening.
- In one game, going from 2560x1440 to 2880x1920 cut measured flicker from
  about 10% to about 2%. Measure your own.
- If no output size gives both the picture and the speed, say so and offer the
  stereo screen.

## Shimmer and haze

- **Haze round near objects** is usually hole filling. It is worst within a
  few metres. View crops of both eyes.
- **Shimmer**: check for camera cuts every frame, then pixels per degree. Then
  switch features off one at a time, head look first. A shimmer in one retrofit
  stopped when head look was off and its cause was not proven, so do not assume
  one.
- **Foveation**: check that the sharp area covers where the user looks. In one
  build it saved about 0.2 ms and visibly hurt the picture. Measure before
  keeping it.

## Speed

Split the frame before optimising: game CPU, game GPU, your warp, copies, and
compositor. Then, in the order that paid off:

1. Remove copies: warp straight into the image you publish. Keep images on the
   GPU.
2. Publish as soon as the picture is ready.
3. Read the newest head pose when GPU work starts, not when the frame begins.
   Ask for the same predicted display time, then submit that pose.
4. Make the depth search cheaper.
5. In-world, skip the corners the lens never shows (`XR_KHR_visibility_mask`,
   or `GetHiddenAreaMesh` in OpenVR). Turn it off for eye dumps, or the corners
   count as holes. The saving depends on the headset.

Watch these:

- **The runtime paces the caller.** `xrWaitFrame` on the game's thread can pull
  the game down to the runtime's rate. Submit from a separate thread. The Vulkan
  queue you gave the runtime then needs a lock: two threads must not use it at
  once.
- The runtime can turn the last picture for head rotation, using its stamped
  pose. **With only colour and a pose, it cannot fix head movement or the game's
  own motion.** Depth helps with the first and motion vectors with the second.
  Both work only if the runtime lists the extension
  (`XR_KHR_composition_layer_depth`, `XR_EXT_frame_synthesis`), and the user may
  have to turn the feature on. Neither replaces a steady frame rate.
- Wrong depth or motion data is worse than none. Depth goes on every eye of a
  projection layer, with near and far in metres (near larger than far means
  reversed). Motion data must separate the game moving the player from the
  head moving, and flag cuts and teleports.
- Game rate and headset rate are separate numbers. Report new pictures per
  second as well as frames per second.
- Video memory runs out before speed does. A larger output can crash a game
  that was already near the limit.
