# magic-vr-pack quest book

The FTB Quests book is generated, not hand-edited. The server build runs
`gen.py` into `config/ftbquests/quests/`, then checks every item, entity,
dimension and advancement ID in the output against the pack's jars
(`registry-ids` from `minecraft-modpack-tools`). A typo fails the build.

## Files

- `gen.py`: chapters, quests, tasks, rewards and loot tables, as Python.
- `lore.json`: Archmage Veyla's line for each quest, keyed by quest slug.
  The build fails if a slug has no line.
- `pictures.py`: the Building School drawings, as text grids. The client build
  renders them to PNG in `kubejs/assets/`, so nobody commits image files.

Each quest description is Veyla's line first, then the plain instruction.

## Editing

1. Change `gen.py`. Keep quest slugs stable: a quest's ID is a hash of its
   slug, so renaming a slug resets that quest's progress for every team.
2. Add a `lore.json` line for each new slug.
3. Preview without a full build:

   ```bash
   python3 gen.py /tmp/quests-out
   ```

4. Build the server package; the build runs the ID check.

`python3 gen.py --dump-outline` prints `slug|title|instruction` for every
quest, which is handy for writing lore lines.

## Dependencies

The book signposts and challenges; it does not gate. Give a quest a
dependency only when the player cannot finish it without the earlier step:
a recipe needs the item, a station makes it, or the game itself blocks the
way (the Twilight Forest does, boss by boss). "Do this first" advice goes in
the text. `q()` therefore adds no dependency unless you pass `deps`. The
final quest of a path or chapter may ask for its challenge quests.

Check a recipe in the mod's jar, not from memory. Some items exist in the
registry but have no recipe and never drop, so the ID check passes and the
quest can never be finished.

Each row reads left to right in the order quests are defined, and a quest
must be defined after its dependencies. `layout()` then shifts quests so that
no line runs through a quest it has nothing to do with.

## Changing a live book without losing progress

FTB Quests stores progress by ID, and tasks and rewards are hashed from the
quest slug and their position in the list. So:

- Keep the slug, and keep the order of a quest's tasks and rewards. Add new
  ones at the end. Moving a quest, retitling it or making it optional is safe.
- Prefer loosening dependencies. A finished quest stays finished, but a new
  dependency can lock a quest that a team had already opened.
- Changing what a task asks for, in the same position, keeps it done for teams
  that had finished it.

## Rules the generator enforces

- No reward from a later act than the chapter's act. Side chapters count
  as act 0.
- No dependency cycles, no unknown dependencies, no duplicate slugs.
- Progress is per FTB team. No task or reward changes the world for
  other players.

## Builder's Guild: adding a season

Season 1 is the `builders_guild` function in `gen.py`: chapter `guild_s1`
in the "Builder's Guild" chapter group. To add Season 2:

1. Copy that function to `builders_guild_s2`, and give the chapter the slug
   `guild_s2` and the title "Season 2".
2. Keep the same group, "Builder's Guild", so it sits under Season 1.
3. Use new quest slugs (prefix them `guild2_`) so Season 1 progress stays.
4. Call the new function from `define()`, after `builders_guild()`.
5. Add the new slugs to `lore.json`.

## Building School

The `building_school` function: chapter `guild_school`, quest slugs prefixed
`school_`. It teaches building techniques and must never gate anything. Its
quests have no dependencies; the numbers and the painted trail show the order.

To add a lesson, call `lesson(...)` with a position and, if a drawing helps,
the name of an entry in `pictures.py`. Preview the drawings with:

```bash
python3 pictures.py /tmp/school-pictures
```

The pictures only reach players through a new client zip. With an older client
the lessons still work, but show a missing-texture square.
