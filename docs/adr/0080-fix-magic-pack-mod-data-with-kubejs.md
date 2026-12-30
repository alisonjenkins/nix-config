# 0080. Fix broken mod data in the magic pack with KubeJS files

- Status: Accepted
- Date: 2026-12-30

## Context

Some mods in the magic VR pack ship data that does not load, or is missing.
Hexerei's willow vines dropped nothing, even with shears, because their loot
table uses `forge:can_tool_perform_action`. NeoForge renamed that condition to
`neoforge:can_item_perform_ability`, and one unknown condition drops the whole
table. The only sign is a log line.

## Decision

`pkgs/magic-vr-pack-server/kubejs/data` holds corrected copies. KubeJS loads
them over the mods' own data. The server's start script copies them on every
boot, so existing worlds get them, and removes only files an earlier release
put there. The client zip carries the same folder for single-player worlds.

The server build runs `check-loot`, which fails on a loot table that still
uses a renamed condition.

| Files | Fixes | Drop when |
|---|---|---|
| `hexerei` willow vines | Renamed condition; middle pieces had no table | Hexerei ships loading tables for both |
| `occultism` slabs | Four otherrock slabs have no table | Occultism adds them |
| `minecraft` pickaxe tag | Six blocks need the right tool, but no tag names one | Each mod tags its own blocks |
| `hexerei` entangled coffer | No table, so TNT or a fake player destroyed it | Hexerei adds one |
| `malum` recipes | 11 repair recipes use an old format | Malum updates them |
| `eidolon_repraised` Tracking affix | Excludes an affix that does not exist | Eidolon Repraised corrects the name |

## Traps

- Malum's `modIdRegex` check is inverted: it skips the mod it names. The
  recipes list items by name instead. New gear in a set must be added by hand.
- An override replaces the mod's file, so a mod update to the same file has no
  effect until the override is removed. Tags are merged, not replaced.
- The arca drops nothing when broken on purpose. Sneak and right-click with an
  empty hand picks it up. Do not add a table for it.

- A survival player's left-click hands over either coffer with its items, with
  or without these files. The files matter for fake players (used by some mod
  machines) and, for the entangled coffer, TNT. A fake player skips that
  left-click, so a test must use a real `ServerPlayer`. Contents stay in the
  world save under the coffer's ID and never spill.

## Alternatives rejected

- **Patch the mod jars.** Every update would need a new patch, and players
  would need the patched jars too.
- **A datapack in the world folder.** Existing worlds would each need it
  copied in, and the world is on the server's volume, not in the image.

## Evidence

A test server compared every block's drops before and after on the same world:
the fixed blocks gained drops and no block lost any. Recipes rose by 11.

Mobs with no drops file were killed 40 times each. A mob must be spawned with
`finalizeSpawn` and ticked first: without that, Goety's haunted armor and
Thaumaturge's wisp wrongly look as if they drop nothing.

## Revisit when

A mod named in the table updates. Remove its files, then check that the drops
or recipes still work.
