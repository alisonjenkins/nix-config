# 0001. Climb from a virtual screen to in-world VR, one mode at a time

- Status: Accepted
- Date: 2026-12-25

## Context

VR was being added to one flat game after another, and each one started from
nothing. Four retrofits had been done with different routes in: a static
recomp that records one frame, two console recomps that can replay their draw
commands, and a mod on a closed game with a separate viewer.

The first long one aimed for the full in-world view early. It got there, but
the picture was soft and slow: a view of about 110° spreads the same pixels
over a much wider angle. Sharpening, mip bias and upscaler presets did not
fix it; only a larger output helped, at a cost in speed. The user stepped back
to a stereo screen. A later retrofit began with a plain virtual screen and was
played in a real headset at that first stage.

## Decision

`home/skills/vr-retrofit/SKILL.md` sets a ladder: virtual screen, stereo
screen, head look, in-world. Each step ships on its own, stays switchable, and
is off by default. The in-world step is offered only after the pixels per
degree have been worked out. The skill is one family with six children, so
only the part in use is loaded.

## Alternatives rejected

- **Go straight to in-world.** It needs camera control, stereo, wide culling
  and spare speed all at once, so a fault in one hides the others.
- **Stop at a virtual screen.** Users asked for depth and head look next, and
  the later steps worked in some games.
- **One skill per route (recomp, mod, emulator).** Camera, comfort, testing and
  picture faults were the same across routes. Only the way in differs, and one
  table covers that.
- **Put it in `programming`.** Most of the value is order of work and fault
  finding, not language rules.

## Consequences

- An early result is less impressive than full VR.
- Numbers in the skill are examples from particular games. They are labelled
  that way and must be measured again.
- Machine-specific facts stay out of the skill, in project notes.

## Evidence

- Doubling was chased as "too much depth" until the depth map was found
  stretched over black bars, up to 20 px off the colour. The alignment fix and
  a comfort limit landed in the same build, so their shares are not known.
- Measured flicker fell from 9.5-9.9% at 2560x1440 to 2.3% at 2880x1920, with
  the same wide view.
- One tunnel shimmer stopped with head look off. Its cause was never proven,
  so the skill lists it as unsolved.

## Revisit when

A retrofit reaches in-world with a picture its user prefers to the stereo
screen, or a new route in does not fit the ladder.
