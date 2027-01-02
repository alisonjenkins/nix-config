# magic-vr-pack

Magic-focused Minecraft 1.21.1 pack on NeoForge, with VR support through Vivecraft.

## Install

1. Import this zip in Prism Launcher (`Add Instance` → `Import`) or the CurseForge launcher.
2. Pick Java 21.0.13.1 or newer. Prism sets the memory and Java arguments from the pack. In the CurseForge launcher, set them by hand from `JVM-ARGS.md`.
3. Launch once without VR to check the pack loads.

## Updating in Prism Launcher

Update the instance you already have. A new instance starts with no map, waypoints or distant terrain.

1. Close the game. If you have changed the instance's settings in Prism, note them down. The update puts back the pack's own memory and Java arguments, and clears your other changes.
2. Choose `Add Instance` → `Import` and paste the link to the new `magic-vr-pack-client.zip` from the release page. Leave the name as it is.
3. Choose `Update existing instance`.
4. Tick the trust box and press `OK`.
5. If you had picked a Java version for this instance, pick it again. The memory and Java arguments are already set.

If Prism does not offer `Update existing instance`, cancel the import. It finds the instance by the zip's file name, so a second download named `magic-vr-pack-client(1).zip` does not match.

Prism 12.0.0 may ask you to trust the pack a second time, with a warning that the `overrides` folder is missing. The update has already finished by then. Press `Cancel`. Prism closes, and you can open it again.

An update keeps your map, waypoints, distant terrain, single-player worlds, screenshots, options and any mods you added. Because it keeps your options, new default keys do not appear by themselves. See [Keys](#keys).

### First update from an instance with a version in its name

Versions up to 0.2.12 made instances named like `magic-vr-pack-client-0.2.12`. Do this once, before step 2:

1. Select the instance you play on and press `F2`.
2. Name it `magic-vr-pack-client`.
3. Say yes when Prism offers to rename the folder too.

## VR

1. Start SteamVR, or another OpenVR-compatible runtime, before the game.
2. Launch the pack. It starts in desktop mode.
3. Click the VR button on the title screen to switch to VR. Vivecraft remembers the choice.

- Without a headset, the game stays in desktop mode.
- The pack pre-sets faster seated-mode turning and a yellow crosshair that turns red on hit.

## Controllers and Steam Deck

Controlify adds controller support. With no controller plugged in, nothing changes.

The first time it sees a controller, it asks to calibrate it. Put the controller down, leave the sticks alone and press `Ready`.

- Controller settings have their own button under `Options` → `Controls`. Bind the mods' own keys there, such as the spell wheel, or put them on the radial menu.
- To keep a plugged-in controller out of the game, pick `Keyboard & Mouse` there.

On a Steam Deck:

1. Add Prism Launcher to Steam as a non-Steam game, and start it from Gaming Mode.
2. In its Steam controller settings, pick a `Gamepad` layout. Controlify then sees the Deck as an Xbox controller.
3. Set the right trackpad to act as a mouse. Some mod screens, such as the world map, are easier with a pointer.
4. In the game, open the controller settings and turn on `Mixed Input` in the `Advanced` group. Without it, the game keeps switching between controller and mouse.

## Shaders

- Iris, Complementary Reimagined, Euphoria Patches and Noble are included.
- Euphoria Patcher builds a patched copy of Complementary on first launch.
- Complementary Reimagined is the default. To use Noble, pick it in the `Shader Packs` list.
- Noble draws distant (Distant Horizons) terrain in plain colours. Leave its `DH Textures` option off: Iris for 1.21.1 does not support it, and Noble fails to load with it on.
- Shaders start off. Turn them on in `Options` → `Video Settings` → `Shader Packs`.
- Shaders cost a lot of frame time in VR. Try them on desktop first.

## Defaults that keep your changes

Default Options copies `config/defaultoptions/` into place on launch, but only where you have no file yet.
Pack updates never overwrite your own settings.

- `servers.dat`: the multiplayer list starts with Magic VR Pack (`magic.alison-jenkins.com`).
- `options.txt`: render distance 8, simulation distance 6, GUI scale 3, first-run tutorial screens skipped.
- `keybindings.txt`: default keys chosen to avoid clashes. See [Keys](#keys).
- `extra/config/iris.properties`: Complementary Reimagined selected, shaders off.
- `extra/shaderpacks/Noble v1.9.9.zip.txt`: Noble's `DH Textures` off.
- `extra/config/DistantHorizons.toml`: LODs hidden behind cave ceilings, no update pop-up.
- `extra/config/vivecraft-client-config.json`: seated-mode turning speed.
- `extra/config/colered-crosshair.json`: crosshair colours (the file name copies the mod's spelling).
- `extra/config/immersive_mc-client.json`: ImmersiveMC (in-world crafting, chests and other blocks) works only while you are in VR.
- `extra/config/inventoryprofilesnext/inventoryprofiles.json`: Inventory Profiles Next's purple Auto Refill arrows hidden. Auto Refill still works.

To get a default back, delete your own copy of that file in the instance folder and relaunch.

An instance from before 0.2.11 still shows the arrows. To hide them, open the Inventory Profiles Next settings, go to `Auto Refill`, and turn off `Show Icons on Enabled Slots` and `Also Show Icons in the Hotbar`.

An instance from before this default still uses ImmersiveMC on a flat screen. To limit it to VR, press `F7` (`,` on older key layouts) in a world, or use the mod's `Config` button in the Mods list, and turn on `Disable ImmersiveMC Unless in VR`. Or delete `config/immersive_mc-client.json` in the instance folder and relaunch.

### Keys

The mods ship with many keys bound twice. `keybindings.txt` gives almost every in-world action its own key.
The exceptions are shared on purpose or are held keys: `F` swaps hands and changes Thaumaturge focus, and left `Alt` is a held key for Iron's Spells and the L2 mods.
Vivecraft presses these same keys, so the layout applies in VR too.

| Key | Action |
|---|---|
| `R` / `V` | Iron's Spells: spell wheel / cast |
| `Z` / `X` / `C` | Ars Nouveau: previous spell / next spell / spell book |
| `G` | Goety: focus wheel |
| `N` / `H` / `Y` | Thaumaturge: Thaumonomicon / hover / caster toggle |
| `` ` `` | Dodge roll |
| `B` / `Alt`+`B` | Sophisticated backpack / Traveler's backpack |
| `I` / `O` | Curios slots / Accessories slots |
| `M` / `U` / `'` | Xaero: world map / new waypoint / waypoint list |
| `F9` | FTB Chunks: claim map |
| `\` | Effortless Building menu |
| `K` | Shaders on or off |
| Mouse button 4, the back side button (hold) | FTB Ultimine: mine the whole vein or shape; up and down arrows change the shape |
| `Alt`+`Y` / `Alt`+`G` | More Overlays: light levels / chunk borders |
| `Alt`+key | Armour, form and mount abilities, terminals and building undo |

Rarely used actions have no key. To find or change one, open `Options` → `Controls` → `Key Binds` and use the search box.

A new instance gets these keys by itself. An instance that already has an `options.txt` keeps its old keys.
To switch it over, use `Reset Keys` on the same screen. This also resets any keys you changed yourself.

In 0.2.11 the FTB Ultimine key was `Caps Lock`. If your mouse has no side buttons, search for `Ultimine` on that screen and pick another key.

### Distant Horizons: turn off the update pop-up

New installs have this off already. If you played an older version of the pack, open `config/DistantHorizons.toml` in the instance folder, find `enableAutoUpdater` under `[client.advanced.autoUpdater]` and set it to `false`.

Do not use the pop-up to update. The pack picks the version, so that everyone matches the server.

### Updating from 0.2.4 or older: Distant Horizons settings

Skip this if you have already played 0.2.5.

Distant Horizons 3.4 and later reset settings saved by older versions. That also brings back terrain showing through cave ceilings. Before you first launch the new version, open `config/DistantHorizons.toml` in the instance folder and do one of these:

- Keep your settings: change `_version = 5` to `_version = 6`.
- Start from the pack's defaults: delete the file.

## Config the pack owns in `overrides/config/`

Updates replace these.

- `ftbquests/`: the quest book (Archmage Veyla's guide), the same one the server ships.
- `l2configs/l2hostility-server.toml`: L2 Hostility with per-section difficulty off (`allowSectionDifficulty = false`), the same file the server ships.
- `thaumaturge-common.toml`: Thaumaturge with no Crimson Cult patrols (`crimsonPatrolChance = 0.0`) and rare fixed Crimson portals in new land (`crimsonPortalRarity = 600`), and no warding of chests and machines (`allowBlockEntities = false`), the same file the server ships.
- `thaumaturgictinkerer-common.toml`: Thaumaturgic Tinkerer with KAMI, its endgame tier, on (`kami = true`), the same file the server ships. Keep it the same as the server's: the switch decides which items exist. Turning KAMI off deletes its items from the world.
- `betterdays-common.toml`: Better Days passes the night quickly while anyone sleeps, and crops, furnaces and other block entities catch up (`randomTickEffect` and `blockEntityEffect` set to `SLEEPING`), the same file the server ships.

- `modernfix-mixins.properties`: ModernFix loads block and item models when they are needed (`mixin.perf.dynamic_resources=true`), which saves over 1 GB. An update also replaces any ModernFix options you set yourself.

## Memory use

The pack includes `magic-vr-memory`, a small mod written for it. It frees or shares data that the game and its mods hold more than once, and removes no feature.

Each of its patches has a switch. If something looks wrong, create `config/magicvrmemory.properties` and turn patches off one at a time, then restart. Updates keep this file.

| Line to add | What to check for |
|---|---|
| `spriteMips=false` | Block and item textures |
| `geckoDedup=false` | Boss, armour and creature animations |
| `dhLight=false`, `dhTextureCache=false` | Distant Horizons terrain light and colour |
| `jeiLazyStacks=false`, `jeiPatchPool=false`, `jeiStartCache=false`, `jeiFocusLists=false` | Recipe viewer |
| `lazyBackpackShapes=false` | Outline of a placed backpack |
| `amalgamModels=false` | Missing or wrong Thaumic Decoration models |
| `blockStateShapes=false`, `lazyCullingShapes=false` | Missing or see-through block faces |
| `lazyResourcePaths=false` | Missing textures, sounds or models |
| `owoDerivedMaps=false` | Item tooltips and item data |
| `mixinTrees=false`, `scanData=false` | Crashes while loading or changing dimension |

## L2 Hostility difficulty

- Mob level still grows with your own kills, distance from spawn and the dimension.
- Killing many mobs in one area no longer makes that area harder.
- A Hostility Orb still clears the sections around it, and cleared sections stay safe.

### Existing worlds and servers

The server overwrites these files and the quest book on its data volume at every start, so a server update applies them.

For an existing single-player world, copy `overrides/config/l2configs/l2hostility-server.toml`, `overrides/config/thaumaturge-common.toml`, `overrides/config/thaumaturgictinkerer-common.toml` and `overrides/config/betterdays-common.toml` from this zip over the same paths in the instance folder, then restart the game.

## Chat on restricted accounts

No Chat Restrictions (client only) lets accounts that Microsoft has blocked from chat, for example UK accounts without an age check, use text chat.

- It turns on the account's chat, multiplayer and Realms permissions inside the game client.
- It skips the client's name-ban check.
- Telemetry and the Microsoft profanity filter stay off by default.
- Blocked players and chat reporting still work as normal.
- Change these in `config/NoChatRestrictions.json`.

The list of mods is in `modlist.html`.
