# Game design for a retrofit

A flat game makes choices for a person looking at a screen. In-world, the same
person is standing inside it. This page is about what to keep, what to change
and in which order. It comes from published developer accounts and design
guides ([sources.md](sources.md)). We have not tried most of it ourselves, and
several accounts are from 2014 to 2017. Lines ending in *(ours)* are our own
advice, with no document behind them.

## Decide how deep to go

| Mode | Design work |
|---|---|
| Virtual or stereo screen | Almost none. Keep the game's camera, pad and menus. Check that text is readable |
| In-world, with a pad | Camera, movement comfort, cutscenes, HUD |
| In-world, with tracked controllers | All of that, plus weapons, objects, menus and one-handed play |

Do not start tracked controllers until in-world with a pad is comfortable
*(ours)*.

## Keep the game's logic, change how the player touches it

- **Leave enemies, encounters and walking speed alone at first.** The old code
  ties them together, so a small change can upset the balance somewhere else.
  After each VR change, play the same section flat and in VR and compare.
- **Put a new action on top of the old one.** Reloading by hand should end in
  the game's own reload *(ours)*. Teleport can fade out, run the normal walk quickly,
  and fade in, so enemies and triggers still work.
- **Skip an action that costs more than it gives.** One published port refused
  hand-over-hand ladders, because enemies would need new behaviour, and moved
  the player to the top instead.
- Check characters who stand close. A companion at a normal flat distance can
  feel too near. Moving them back can change who enemies attack.

## Third-person cameras

- **Two routes have worked:** fixed cameras that the player looks around from,
  and a follow camera that moves gently. Follow is closer to most flat games,
  and it is the one that can make people sick.
- For a follow camera, keep the distance steady, and let the character move a
  little before the camera does. Do not swing it behind the character unasked
  *(ours)*.
- For a fixed camera, cut in an instant, at a doorway. Keep the character in
  the same part of the view across the cut.
- Never aim the camera at something by turning the player's view. Use light,
  sound or a character to draw the eye *(ours)*.

## World scale

- **Scale is a design choice as well as a fact.** The real scale makes a person
  look person-sized. A smaller world looks like a model on a table, and in one
  published game that also made the camera calmer.
- Scale eye distance and head movement **together**. Changing one alone makes
  the depth and the movement disagree *(ours)*.
- In first person, stay at the real scale. Check it against a door or a chair
  *(ours)*.
- Set the player's height with a quick recalibrate button, for sitting and for
  standing.

## Walls and leaning

The player can put their head through a wall. Do not stop the view: that
breaks the rule that the head always wins. Fade to black as the head goes in,
and bring the picture back as it comes out. Let the player lean a little
without the body moving.

## Cutscenes, takeovers and quick-time events

- Show cutscenes on the virtual screen, or cut to a still viewpoint with a
  short fade to black. Do not play a moving film camera in-world.
- The same goes for finishers, vaults and falls that take the camera *(ours)*.
- Slow down or remove prompts that need a fast reaction. Let people turn the
  waiting time up.

## Hands and controllers

- Pick one way to grab and use it everywhere. Offer both hold and toggle.
- Do not stop the drawn hand at a wall. Show it passing through as a ghost, so
  it always matches the real hand.
- Do not make people bend for dropped items. Let them pull items from a
  distance.
- Avoid pressing two buttons at once, and long work with the arms raised.
- Show a picture of the controller in the headset when teaching buttons.

## Menus, text and targets

- **Size by angle, not by pixels.** Make a button at least 3° across for a hand
  or pointer. That is about 22 mm at 0.42 m.
- Put status on something in the world when the game allows it, such as a
  watch. Otherwise follow the HUD rules in
  [camera-and-hud.md](camera-and-hud.md#hud-and-menus).
- Keep tutorial text away from the edges of the view. Test all text in the
  headset: a screenshot does not show if it can be read.
- Subtitles: on a dark box, two short lines, never hidden behind the scene.
  Name the speaker and point to them if they are out of view.

## Sound

Give each sound with a source in the world a direction that stays put when the
head turns. Check this in every head-look mode: many flat games take the
direction from the game's camera, which does not turn *(ours)*. Music can stay plain
stereo.

## Let more people play

Plan these before the controls are final, because they are hard to add later:

- playable sitting, and with one hand or one controller
- turning without moving the head or neck
- more than one way to move: smooth, snap turn, teleport
- nothing told only by sound, or only by colour
- a switch for flashing: no more than three flashes a second

## First ten minutes

Start in a calm place. Let people choose comfort settings before the first
movement, in plain words. Get to real play quickly, and leave long
introductions out of the way. Expect shorter sessions than on a flat screen,
so let people save or stop often *(ours)*.
