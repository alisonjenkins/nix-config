---
name: vr-retrofit
description: >-
  Use when adding VR to a game that never had it: a mod, static recomp, emulator or engine hook that needs stereo 3D, a virtual screen in the headset, head look or a full in-world view. Also when a retrofit looks wrong: double vision, flat or no depth, haze, shimmer, blurry picture, aim off, motion sickness, the world rolls with the head, OpenXR or SteamVR errors, it must be tested without a headset, or you must choose what to redesign for VR. Not for VR streaming or headset setup alone.
metadata:
  summary: "Use when adding VR to a flat game or recomp: stereo 3D, virtual screen, head look, SteamVR/OpenXR; headset: double, no depth, blurry, reticle off, motion sick."
---

# VR retrofit

Adding VR to a game that was built for a flat screen. The rules come from
several retrofits with different routes in (decision vr-retrofit/0001), and
from runtime makers' documents and developer accounts ([sources.md](sources.md), decision
vr-retrofit/0003). Where a cause was never proven, the text says so.

## Before writing code

1. **Prove the flat game first.** It must boot, play and exit cleanly without
   any VR code. Raise what it already offers (resolution, MSAA, widescreen)
   before adding a headset: every later step shows those pixels bigger.
2. **Find the way in.** Answer the questions in
   [stereo.md](stereo.md#questions-that-pick-the-route): can the game draw a
   frame twice, is there a depth buffer that lines up with the colour, can you
   read and turn the camera, where is the finished picture without the HUD.
3. **Build the test rig before the feature.** You need a fake head and a way
   to save both eyes, or every check costs the user a headset session
   ([testing.md](testing.md)).
4. **Fix the units before depth or head movement.** A plain virtual screen does
   not need them. Write down how many game units make a metre and how you
   found it (near plane, a character's height, camera distance). Every depth
   and head-movement number depends on it.

## Climb the ladder, one mode at a time

| Step | What the user gets | What it needs |
|---|---|---|
| 1. Virtual screen | The flat game on a big screen in the headset | The finished picture |
| 2. Stereo screen | The same screen with depth | Two views, or depth plus colour |
| 3. Head look | The drawn view follows the head | Camera control |
| 4. In-world | The picture fills the view, at true angles | All of it, plus a much wider view and spare speed |

- **Ship step 1 first, and each step on its own.** Each one is playable, and
  each proves a layer the next one needs.
- **Step 4 is not the automatic goal.** It spreads the same pixels over a far
  wider angle, so it can look worse and run slower than step 2. One retrofit
  reached step 4 and its user went back to the stereo screen for picture and
  speed. Work out pixels per degree before promising it
  ([picture-and-speed.md](picture-and-speed.md)).
- Steps 2 and 3 can swap. Head look needs the camera; depth does not.
- **Keep every mode switchable, with VR off by default.** With VR off the game
  must behave as if the code were not there. If no headset answers, open the
  normal window.
- Never quit the game because the headset disconnected. Keep running and let
  the user reconnect.

## Hard rules

- **Turn only the drawn view.** Game logic, steering and aim keep the camera
  the game made ([camera-and-hud.md](camera-and-hud.md)).
- **A clean picture proves nothing about depth.** Measure the left/right
  shift. Two identical eyes also look clean.
- **Stamp each frame with the pose it was drawn with**, not with the newest
  head pose.
- **One change per headset look, and one concrete question.** "Close your left
  eye: do you see one or two?" gets an answer you can use. "Is it better?"
  does not.
- **Only the user's headset verdict closes a visual fault.** Until then report
  "built and measured, headset verdict pending", never "fixed"
  (decision vr-retrofit/0002).
- **Do not touch a running session.** No rebuild in place, restart, install or
  heavy job while the user is in the headset. Build elsewhere, then swap with a
  backup and a tested undo.
- Mute test runs unless the user agreed to sound, and use copied saves.

## Something looks wrong

Start from the symptom table in [symptoms.md](symptoms.md). It gives the
cheapest check that splits the causes. Do not start by tuning strength.

## Routing

| Doing | Read |
|---|---|
| Choosing how to get two eyes; tap point, depth format, convergence, hole filling | [stereo.md](stereo.md) |
| Head look, camera hooks, cutscenes and scopes, HUD, reticle and aim, motion sickness, turning | [camera-and-hud.md](camera-and-hud.md) |
| What to keep or redesign: third-person camera, world scale, walls, cutscenes, hands, menus, subtitles, sound, accessibility | [game-design.md](game-design.md) |
| Testing without a headset: fake head, simulated headset, eye dumps, replays; asking the user for a check | [testing.md](testing.md) |
| Blurry, shimmering or slow; field of view, output size, latency, frame pacing | [picture-and-speed.md](picture-and-speed.md) |
| OpenXR or SteamVR on Linux, the frame loop, colour format, recentre events, overlays, starting from Steam, controllers, installing builds | [runtime-linux.md](runtime-linux.md) |
| A fault the user or a check reported | [symptoms.md](symptoms.md) |
| Checking a rule against the official documents | [sources.md](sources.md) |

## Related skills

- `debugging` for the general method, `testing` for the test code itself.
- `programming` before changing any code, `infra` before a system switch.
