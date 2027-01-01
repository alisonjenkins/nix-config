# magic-vr-claims

A small server-side mod for the [magic VR pack](../magic-vr-pack-server/).
It makes some Thaumaturgic Tinkerer and Thaumic Decoration items respect FTB Chunks claims.

Without it, these Thaumaturgic Tinkerer items change blocks inside another team's claim:

| Item | What is checked | Whose rights count |
|---|---|---|
| Imbued Fire, all kinds | Each block it lights or converts | The claim the fire burns in |
| Transvector Dislocator | Both ends, at every swap | The claim the dislocator stands in |
| Dislocation focus | The block picked up, and the place it is put down | The casting player |
| Portal Rift | Each block it eats | The claim the rift stands in |
| Nether and End phials | Where the rift opens, or the block that is cut | The player using the phial |
| Dimensional Cutter | Every portal and frame block. One protected block refuses the whole cut | The player using the cutter |
| Mobilizer | Each step, before it picks anything up. It turns round as at a wall | The claim the Mobilizer stands in |
| Remote Placer | The spot it places in. A refusal keeps the block in the placer | The claim the placer stands in |
| Awakened Ichorcloth Boots | Each block they turn to grass | The player wearing them |
| Placement Mirror | The spot each block is placed in. Protected spots are skipped and use nothing up | The player using the mirror |
| Smelting focus | The block it smelts | The casting player |
| Aqua effect | Each lava block it turns to obsidian | The player with the effect |

Thaumic Decoration puts several small pieces in one block, using Amalgam Lib. The player's rights count for these:

| Action | What goes wrong without the check |
|---|---|
| Adding a piece to a block that already holds one | It works across a claim border. A glowing piece, such as vis crystals, is also copied: it is added, and the player keeps the item |
| Stacking a label on a label | It works where a claim lets everyone interact but not edit |
| Picking a piece, plate, brace or filter up by hand | The same |

Nothing is used up, lost or copied when a change is refused.

The Remote Placer and the Placement Mirror check only the spot a block is placed in. So the second half of
a bed, or of another item that fills more than one block, can still cross the edge of a claim. FTB Chunks
has the same gap when a player places a bed by hand.

## The rule

- For a player, the mod asks FTB Chunks the same question as for breaking or placing a block.
  Allies, public claims, fake players and admin bypass work as FTB Chunks is set up.
- Without a player, the source has the rights of the claim it stands in.
  It may change its own team's claims, unclaimed land, claims open to everyone, and claims of a
  team that has its team's owner as an ally.
- So fire, a rift or a dislocator on **unclaimed** land can't change your own claim. Put it inside the claim.

`fire_spread_protection` does not matter here: Imbued Fire follows the rule above whatever it is set to.
So it enters another team's claim only if that claim is open to everyone, or open to its allies and the fire's team is one.

Stormbreaker's rupture needs no check here. FTB Chunks already stops its blast and fire inside a claim.

## If something is missing or has changed

The game still starts. The mod logs one warning and leaves the item as it was:

- FTB Chunks, Thaumaturgic Tinkerer, Amalgam Lib or Thaumic Decoration is not installed.
- An item's code is no longer what the mod expects. The warning says `is NOT stopped by claims`.

The Nix build fails in two cases, so an update can't drop the protection unnoticed:

- The pack's version of one of the three mods is not the one in `testedFiles` ([default.nix](default.nix)).
- A Thaumaturgic Tinkerer item's code does not match [TargetShape.java](src/main/java/magicvrclaims/plugin/TargetShape.java).

The build can't check the code of Amalgam Lib and Thaumic Decoration. Their licences keep their jars out of the Nix store.

## After a Thaumaturgic Tinkerer update

1. Read what changed in the classes the mixins target.
2. Fix the mixins and `TargetShape.java` if the build says so.
3. On a test server, claim a chunk with one player. Try every item in the table with another player:
   inside that claim, on unclaimed land, in the player's own claim, and as an ally.
   Only the first should be refused. Try a dislocator that was linked before the chunk was claimed.
4. Put the new file name in `testedFiles`.

## After an Amalgam Lib or Thaumic Decoration update

1. Download the new jar yourself, outside this repo.
2. Check it against [DecorationShapes.java](src/main/java/magicvrclaims/plugin/DecorationShapes.java).
   Run `TargetShapeTest` the way `default.nix` does, with the jar as the last argument.
   Use `amalgam` for Amalgam Lib and `decoration` for Thaumic Decoration.
3. On a test server, try every action in the second table in the same places as above.
   Also try a claim where everyone may interact but only allies may edit.
   Add vis crystals from across a claim border, and count them afterwards.
4. Put the new file name in `testedFiles`.

## Adding another mod

Each mod gets its own optional mixin config, so a problem with one leaves the others working.

1. Call [Claims](src/main/java/magicvrclaims/claim/Claims.java) from the mixins. It knows nothing about any mod:
   - `mayEdit(actor, pos)` when a player makes the change.
   - `mayAffect(level, source, target)` when a block or entity does, without a player.
2. Add a subclass of [ClaimsPlugin](src/main/java/magicvrclaims/plugin/ClaimsPlugin.java) with a no-argument constructor.
   It passes the mod's id and a map of expected shapes, like `TargetShape.EXPECTED`.
3. Add a `<name>.mixins.json` with that plugin, `"required": false` and `"defaultRequire": 0`.
4. Add a `[[mixins]]` entry and an optional dependency to `neoforge.mods.toml`.
5. In `default.nix`, pin the tested version. Give `TargetShapeTest` the new config, shapes and jar too.

## Stubs

Minecraft's classes come from `stubs/`, which holds signatures only.
Check them by hand after a Minecraft or NeoForge update.
[magic-vr-memory's README](../magic-vr-memory/README.md) explains how to get `$CP`:

```sh
python3 -I ../magic-vr-memory/check-stubs.py --partial --src stubs --real "$CP"
```

## Licence

The code here is original and MIT. No Thaumaturgic Tinkerer, Amalgam Lib or Thaumic Decoration code is copied or shipped in it.
