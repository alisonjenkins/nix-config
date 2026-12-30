#!/usr/bin/env python3
"""Generate the magic-vr-pack FTB Quests book.

Usage:
  gen.py OUT_DIR          write config/ftbquests/quests/ into OUT_DIR
  gen.py --dump-outline   print slug|title|plain for every quest, chapter and table

Quest text comes in two parts: an in-character line by Archmage Veyla from
lore.json (keyed by slug), and the plain instruction written here. The
generator fails if a slug has no lore line, so the two files stay in step.

IDs are derived from slugs, so re-running the generator keeps every quest's
ID stable and players keep their progress across pack updates. Rename a slug
and that quest's progress resets.
"""
import hashlib
import json
import math
import sys
from pathlib import Path

import pictures

HERE = Path(__file__).resolve().parent

# ---------------------------------------------------------------- SNBT ----


class L(int):
    """SNBT long: 5L."""


class D(float):
    """SNBT double: 1.5d."""


class F(float):
    """SNBT float: 2.0f."""


BARE_KEY = set("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789_-.+")


def snbt_str(s):
    if any(ord(c) < 0x20 for c in s):
        raise ValueError(f"control character in SNBT string: {s!r}")
    return json.dumps(s, ensure_ascii=False)


def snbt_key(k):
    return k if k and set(k) <= BARE_KEY else snbt_str(k)


def snbt(v, ind=0):
    pad = "\t" * (ind + 1)
    end = "\t" * ind
    if isinstance(v, bool):
        return "true" if v else "false"
    if isinstance(v, L):
        return f"{int(v)}L"
    if isinstance(v, D):
        return f"{float(v)}d"
    if isinstance(v, F):
        return f"{float(v)}f"
    if isinstance(v, int):
        return str(v)
    if isinstance(v, str):
        return snbt_str(v)
    if isinstance(v, dict):
        if not v:
            return "{ }"
        body = "\n".join(f"{pad}{snbt_key(k)}: {snbt(v[k], ind + 1)}" for k in sorted(v))
        return "{\n" + body + "\n" + end + "}"
    if isinstance(v, (list, tuple)):
        if not v:
            return "[ ]"
        return "[\n" + "\n".join(pad + snbt(x, ind + 1) for x in v) + "\n" + end + "]"
    raise TypeError(f"cannot write {type(v).__name__} as SNBT")


# ----------------------------------------------------------------- IDs ----

_seen_ids = {}


def hid(key):
    n = int.from_bytes(hashlib.sha256(key.encode()).digest()[:8], "big") & 0x7FFF_FFFF_FFFF_FFFF
    h = f"{n:016X}"
    if h == "0000000000000001":
        raise ValueError(f"{key}: hashes to the reserved file ID")
    if _seen_ids.setdefault(h, key) != key:
        raise ValueError(f"ID collision: {key} and {_seen_ids[h]}")
    return h


def item(spec):
    """'ns:id' or 'ns:id*N' -> (id, count)."""
    iid, _, n = spec.partition("*")
    return iid, int(n or 1)


# ------------------------------------------------------- reward tables ----

ACT_XP = {0: 50, 1: 100, 2: 200, 3: 400, 4: 800, "side": 75}


class Table:
    all = {}

    def __init__(self, slug, title, act, entries, icon, crate=None, loot_size=1):
        self.slug, self.title, self.act = slug, title, act
        self.entries, self.icon, self.crate, self.loot_size = entries, icon, crate, loot_size
        self.id = hid(f"table:{slug}")
        Table.all[slug] = self

    def snbt(self, order):
        rewards = []
        for i, (spec, weight) in enumerate(self.entries):
            iid, n = item(spec)
            r = {"id": hid(f"entry:{self.slug}:{i}"), "item": {"count": n, "id": iid}, "type": "item"}
            if weight != 1:
                r["weight"] = F(weight)
            rewards.append(r)
        d = {
            "filename": self.slug,
            "id": self.id,
            "loot_size": self.loot_size,
            "order_index": order,
            "rewards": rewards,
        }
        if self.crate:
            name, color = self.crate
            d["hide_tooltip"] = True
            d["icon"] = {"components": {"ftbquests:loot_crate": self.slug}, "id": "ftbquests:lootcrate"}
            d["loot_crate"] = {
                "color": color,
                "drops": {"boss": 0, "monster": 0, "passive": 0},
                "glow": True,
                "item_name": name,
                "string_id": self.slug,
            }
        else:
            d["icon"] = {"id": self.icon}
        return d


def tables():
    T = Table
    # Loot crates, one per act. Contents never reach past their own act.
    T("hearthstone", "Hearthstone Crate", 0, [
        ("minecraft:bread*8", 3), ("minecraft:iron_ingot*6", 3), ("minecraft:torch*32", 3),
        ("waystones:warp_scroll*2", 2), ("minecraft:experience_bottle*8", 2),
        ("farmersdelight:rope*16", 2), ("minecraft:cooked_beef*8", 2),
    ], "minecraft:chest", crate=("Hearthstone Crate", "#C98B4A"))
    T("spark", "Spark Crate", 1, [
        ("ars_nouveau:source_gem*8", 3), ("irons_spellbooks:arcane_essence*8", 3),
        ("irons_spellbooks:common_ink*4", 2), ("hexerei:selenite_shard*6", 2),
        ("minecraft:lapis_lazuli*16", 3), ("minecraft:amethyst_shard*12", 3),
        ("minecraft:ender_pearl*4", 2), ("minecraft:gold_ingot*8", 3),
    ], "minecraft:chest", crate=("Spark Crate", "#7FD3FF"))
    T("path", "Pathfinder Crate", 2, [
        ("ars_nouveau:source_gem*32", 3), ("irons_spellbooks:uncommon_ink*4", 2),
        ("naturesaura:gold_leaf*8", 2), ("enchanted:mutandis*8", 2),
        ("theurgy:mercury_shard*8", 2), ("minecraft:diamond*4", 3),
        ("minecraft:ender_pearl*8", 3), ("minecraft:blaze_rod*6", 2),
    ], "minecraft:chest", crate=("Pathfinder Crate", "#B57CFF"))
    T("ascendant", "Ascendant Crate", 3, [
        ("apotheosis:sigil_of_socketing*2", 2), ("apotheosis:gem_dust*16", 3),
        ("relics:relic_experience_bottle*4", 2), ("aether:ambrosium_shard*16", 2),
        ("aether:zanite_gemstone*8", 2), ("minecraft:diamond*8", 3),
        ("minecraft:netherite_scrap*2", 2), ("irons_spellbooks:rare_ink*2", 2),
    ], "minecraft:chest", crate=("Ascendant Crate", "#FFD24A"))
    T("cataclysm", "Cataclysm Crate", 4, [
        ("minecraft:netherite_ingot*2", 3), ("irons_spellbooks:epic_ink*2", 2),
        ("cataclysm:ancient_metal_ingot*4", 2), ("minecraft:enchanted_golden_apple", 2),
        ("apotheosis:sigil_of_enhancement*2", 2), ("relics:relic_experience_bottle*8", 2),
    ], "minecraft:chest", crate=("Cataclysm Crate", "#FF4A4A"))

    # Side chapter tables.
    T("guild", "Guild Deco Bundle", 0, [
        ("minecraft:sea_lantern*16", 1), ("minecraft:end_rod*16", 1), ("minecraft:amethyst_block*16", 1),
        ("minecraft:crying_obsidian*16", 1), ("minecraft:prismarine_bricks*32", 1),
        ("minecraft:mud_bricks*64", 1), ("minecraft:calcite*64", 1), ("minecraft:tuff_bricks*64", 1),
        ("minecraft:cherry_planks*64", 1), ("minecraft:ochre_froglight*8", 1),
        ("minecraft:verdant_froglight*8", 1), ("minecraft:pearlescent_froglight*8", 1),
    ], "minecraft:amethyst_block")
    T("guild_tools", "Builder's Tool", 0, [
        ("buildinggadgets2:gadget_building", 1), ("buildinggadgets2:gadget_exchanging", 1),
        ("buildinggadgets2:gadget_copy_paste", 1), ("chiselsandbits:chisel_diamond", 1),
        ("effortlessbuilding:randomizer_tool", 1), ("framedblocks:framed_hammer", 1),
    ], "buildinggadgets2:gadget_building")
    T("tinker", "Tinker's Box", 0, [
        ("computercraft:disk*4", 1), ("minecraft:redstone*32", 1), ("minecraft:gold_ingot*8", 1),
        ("computercraft:cable*16", 1), ("computercraft:wired_modem*4", 1),
    ], "computercraft:computer_normal")
    T("explorer", "Explorer's Pack", 0, [
        ("minecraft:map*4", 1), ("minecraft:spyglass", 1), ("minecraft:golden_carrot*16", 1),
        ("waystones:warp_scroll*3", 1), ("waystones:return_scroll*3", 1),
    ], "minecraft:filled_map")
    T("hunter", "Hunter's Spoils", 0, [
        ("minecraft:golden_apple*2", 1), ("minecraft:arrow*64", 1), ("minecraft:cooked_porkchop*16", 1),
        ("minecraft:iron_ingot*12", 1),
    ], "minecraft:iron_sword")
    T("hearth", "Hearth Basket", 0, [
        ("farmersdelight:beef_stew*4", 1), ("farmersdelight:chicken_soup*4", 1),
        ("farmersdelight:fish_stew*4", 1), ("farmersdelight:baked_cod_stew*4", 1),
        ("farmersdelight:pumpkin_soup*4", 1), ("farmersdelight:honey_glazed_ham_block", 1),
    ], "farmersdelight:cooking_pot")

    # Choice tables. Each offers a taste of a path the team may not have
    # started, but only from items that path makes at that act.
    T("sampler", "A Taste of Each Path", 1, [
        ("ars_nouveau:imbuement_chamber", 1), ("occultism:golden_sacrificial_bowl", 1),
        ("naturesaura:nature_altar", 1),
    ], "minecraft:nether_star")
    T("cross_arcane", "Arcane Path: A Gift Outward", 2, [
        ("malum:spirit_altar", 1), ("naturesaura:gold_powder*16", 1),
    ], "ars_nouveau:source_gem")
    T("cross_occult", "Occult Path: A Gift Outward", 2, [
        ("ars_nouveau:source_gem*32", 1), ("naturesaura:gold_powder*16", 1),
    ], "malum:spirit_altar")
    T("cross_natural", "Natural Path: A Gift Outward", 2, [
        ("ars_nouveau:source_gem*32", 1), ("malum:spirit_altar", 1),
    ], "naturesaura:gold_powder")


# ------------------------------------------------------------ chapters ----

class Quest:
    def __init__(self, ch, slug, title, tasks, plain, deps, icon, rewards, shape, size, any_dep, optional):
        self.ch, self.slug, self.title, self.tasks, self.plain = ch, slug, title, tasks, plain
        self.deps, self.icon, self.rewards = deps, icon, list(rewards)
        self.shape, self.size, self.any_dep, self.optional = shape, size, any_dep, optional
        self.id = hid(f"quest:{slug}")


class Chapter:
    all = []

    def __init__(self, slug, title, group, icon, act, crate=None, plain=""):
        self.slug, self.title, self.group, self.icon, self.act = slug, title, group, icon, act
        self.crate, self.plain = crate, plain
        self.id = hid(f"chapter:{slug}")
        self.quests = []
        self.images = []
        self.row = 0
        self.branch_rows = {}
        Chapter.all.append(self)

    def branch(self, row):
        """Lay the following quests out on a new row."""
        self.row = row
        return self

    def q(self, slug, title, tasks, plain, deps=(), icon=None, rewards=(), shape=None,
          size=None, any_dep=False, boss=False, optional=False, pos=None):
        """plain is one line, or a list of description lines. pos places the quest by hand."""
        if isinstance(deps, str):
            deps = [deps]
        rewards = list(rewards)
        if boss:
            shape, size = shape or "gear", size or 1.5
            if self.crate:
                rewards.append(f"team:loot:{self.crate}")
        quest = Quest(self, slug, title, tasks if isinstance(tasks, list) else [tasks], plain,
                      list(deps), icon, rewards, shape, size, any_dep, optional)
        quest.row, quest.pos = self.row, pos
        self.quests.append(quest)
        return quest


def task_snbt(qslug, i, spec):
    tid = hid(f"task:{qslug}:{i}")
    kind, _, arg = spec.partition(":")
    if kind == "i":
        iid, n = item(arg)
        t = {"id": tid, "item": {"count": 1, "id": iid}, "type": "item"}
        if n > 1:
            t["count"] = L(n)
        return t
    if kind == "k":
        eid, n = item(arg)
        return {"entity": eid, "id": tid, "type": "kill", "value": L(n)}
    if kind == "d":
        return {"dimension": arg, "id": tid, "type": "dimension"}
    if kind == "a":
        return {"advancement": arg, "criterion": "", "id": tid, "type": "advancement"}
    if kind == "c":
        return {"id": tid, "type": "checkmark"}
    raise ValueError(f"{qslug}: unknown task spec {spec!r}")


def title_tag(name):
    """A name tag that carries a title, as a trophy reward."""
    return ("tag", name)


def reward_snbt(quest, i, spec, act):
    rid = hid(f"reward:{quest.slug}:{i}")
    team = False
    if isinstance(spec, tuple) and spec[0] == "tag":
        r = {"id": rid, "item": {"components": {"minecraft:custom_name": json.dumps(spec[1])},
                                 "count": 1, "id": "minecraft:name_tag"}, "type": "item"}
        return r, None
    if spec.startswith("team:"):
        team, spec = True, spec[5:]
    kind, _, arg = spec.partition(":")
    if kind in ("loot", "choice", "random"):
        table = Table.all.get(arg)
        if table is None:
            raise ValueError(f"{quest.slug}: unknown reward table {arg!r}")
        table_act = table.act
        chapter_act = 0 if act == "side" else act
        if table_act > chapter_act:
            raise ValueError(f"{quest.slug}: table {arg} is act {table_act}, chapter is act {chapter_act}")
        r = {"id": rid, "table_id": L(int(table.id, 16)), "type": kind}
    elif kind == "item":
        iid, n = item(arg)
        r = {"id": rid, "item": {"count": n, "id": iid}, "type": "item"}
    else:
        raise ValueError(f"{quest.slug}: unknown reward spec {spec!r}")
    if team:
        r["team_reward"] = True
    return r, None


SPACING = 1.5
ROW_SPACING = 2.5


def hits_line(point, radius, start, end):
    """Whether a circle touches the dependency line from start to end."""
    (px, py), (ax, ay), (bx, by) = point, start, end
    dx, dy = bx - ax, by - ay
    along = max(0, min(1, ((px - ax) * dx + (py - ay) * dy) / (dx * dx + dy * dy)))
    return math.dist(point, (ax + along * dx, ay + along * dy)) < radius


def layout(ch):
    """Each row reads left to right in the order quests are defined.

    A quest that follows on from the last one, or that has no dependency in
    its row, takes the next column. Quests that share a dependency stack in
    the column after it. Quests then shift up, down or right to keep clear of
    each other, and to keep a dependency line from running through a quest
    that has nothing to do with it. A chapter placed by hand is left alone.
    """
    if ch.quests and all(q.pos for q in ch.quests):
        for q in ch.quests:
            q.x, q.y = q.pos
        return
    if any(q.pos for q in ch.quests):
        raise ValueError(f"{ch.slug}: give every quest a pos, or none")
    by_slug = {q.slug: q for q in ch.quests}
    radius = {q.slug: (q.size or 1) / 2 for q in ch.quests}
    inside = {q.slug: [s for s in q.deps if s in by_slug] for q in ch.quests}
    lines = [(dep, slug) for slug, deps in inside.items() for dep in deps]
    wanted, at, row_end, row_last = {}, {}, {}, {}

    def muddled(slug, dep, other):
        """Whether the line from dep to slug runs through an unrelated quest."""
        return (other != slug and other not in inside[slug] and other in at
                and hits_line(at[other], radius[other], at[dep], at[slug]))

    def cost(slug):
        """Distance from the wanted spot, plus a penalty per muddled line."""
        x, y = at[slug]
        followers = [end for dep, end in lines if dep == slug and end in at]
        if any(x <= at[dep][0] for dep in inside[slug]) or any(x >= at[end][0] for end in followers):
            return math.inf
        if any(math.dist(at[slug], spot) < radius[slug] + radius[s] for s, spot in at.items() if s != slug):
            return math.inf
        count = 0
        for dep, end in lines:
            if dep in at and end in at:
                others = at if slug in (dep, end) else [slug]
                count += sum(muddled(end, dep, other) for other in others)
        return count * 10 + abs(x - wanted[slug][0]) + abs(y - wanted[slug][1])

    def settle(slug):
        x, y = wanted[slug]
        best = (math.inf, None)
        for dx in range(7):
            for dy in (0, 1, -1, 1.5, -1.5):
                at[slug] = (x + dx * SPACING, y + dy)
                best = min(best, (cost(slug), at[slug]), key=lambda c: c[0])
        if best[1] is None:
            raise ValueError(f"{ch.slug}: no free spot for {slug}")
        at[slug] = best[1]

    for q in ch.quests:
        missing = [s for s in inside[q.slug] if s not in at]
        if missing:
            raise ValueError(f"{ch.slug}: {q.slug} is defined before its dependency {missing[0]}")
        after = max((at[s][0] + SPACING for s in inside[q.slug]), default=0)
        in_row = [s for s in inside[q.slug] if by_slug[s].row == q.row]
        x = max(after, row_end.get(q.row, -SPACING) + SPACING)
        if in_row and row_last[q.row] not in in_row:
            x = after
        wanted[q.slug] = (x, q.row * ROW_SPACING)
        settle(q.slug)
        row_end[q.row] = max(row_end.get(q.row, 0), at[q.slug][0])
        row_last[q.row] = q.slug
    for _ in range(4):
        for slug in at:
            settle(slug)
    for q in ch.quests:
        q.x, q.y = at[q.slug]


# --------------------------------------------------------------- build ----


def load_lore():
    return json.loads((HERE / "lore.json").read_text(encoding="utf-8"))


def check_no_cycles(quests_by_slug):
    """Reject dependency cycles across the whole book; layout() only sees one chapter."""
    done, visiting = set(), set()

    def visit(slug):
        if slug in done:
            return
        if slug in visiting:
            raise ValueError(f"dependency cycle through {slug}")
        visiting.add(slug)
        for dep in quests_by_slug[slug].deps:
            visit(dep)
        visiting.discard(slug)
        done.add(slug)

    for slug in quests_by_slug:
        visit(slug)


def build(out):
    lore = load_lore()
    quests_by_slug = {}
    for ch in Chapter.all:
        for q in ch.quests:
            if q.slug in quests_by_slug:
                raise ValueError(f"duplicate quest slug {q.slug}")
            quests_by_slug[q.slug] = q
    for q in quests_by_slug.values():
        for dep in q.deps:
            if dep not in quests_by_slug:
                raise ValueError(f"{q.slug}: unknown dependency {dep}")
    check_no_cycles(quests_by_slug)

    missing = [q.slug for q in quests_by_slug.values() if not lore.get(q.slug)]
    if missing:
        raise ValueError(f"lore.json has no line for: {', '.join(missing)}")

    root = Path(out) / "config" / "ftbquests" / "quests"
    (root / "chapters").mkdir(parents=True, exist_ok=True)
    (root / "reward_tables").mkdir(parents=True, exist_ok=True)
    (root / "lang").mkdir(parents=True, exist_ok=True)

    lang = {"file.0000000000000001.title": "&dArchmage Veyla's Guide"}

    groups = {}
    for ch in Chapter.all:
        if ch.group and ch.group not in groups:
            groups[ch.group] = hid(f"group:{ch.group}")
    group_list = [{"id": gid} for gid in groups.values()]
    for name, gid in groups.items():
        lang[f"chapter_group.{gid}.title"] = name

    (root / "data.snbt").write_text(snbt({
        "default_autoclaim_rewards": "disabled",
        "default_consume_items": False,
        "default_quest_disable_jei": False,
        "default_quest_shape": "circle",
        "default_reward_team": False,
        "detection_delay": 20,
        "disable_gui": False,
        "drop_loot_crates": False,
        "grid_scale": D(0.5),
        "lock_message": "",
        "pause_game": False,
        "progression_mode": "flexible",
        "show_lock_icons": True,
        "version": 13,
    }) + "\n", encoding="utf-8")
    (root / "chapter_groups.snbt").write_text(snbt({"chapter_groups": group_list}) + "\n", encoding="utf-8")

    for order, table in enumerate(Table.all.values()):
        (root / "reward_tables" / f"{table.slug}.snbt").write_text(snbt(table.snbt(order)) + "\n", encoding="utf-8")
        lang[f"reward_table.{table.id}.title"] = table.title

    for order, ch in enumerate(Chapter.all):
        layout(ch)
        lang[f"chapter.{ch.id}.title"] = ch.title
        if ch.plain:
            lang[f"chapter.{ch.id}.chapter_subtitle"] = [ch.plain]
        qs = []
        for q in ch.quests:
            first_task = q.tasks[0]
            icon = q.icon
            if icon is None and first_task[0] in "i" and first_task[1] == ":":
                icon = item(first_task[2:])[0]
            d = {
                "dependencies": [quests_by_slug[s].id for s in q.deps],
                "id": q.id,
                "rewards": [],
                "tasks": [task_snbt(q.slug, i, t) for i, t in enumerate(q.tasks)],
                "x": D(q.x),
                "y": D(q.y),
            }
            if icon:
                d["icon"] = {"id": icon}
            if q.shape:
                d["shape"] = q.shape
            if q.size:
                d["size"] = D(q.size)
            if q.any_dep:
                d["dependency_requirement"] = "one_completed"
            if q.optional:
                d["optional"] = True
            xp = ACT_XP[ch.act]
            d["rewards"].append({"id": hid(f"reward:{q.slug}:xp"), "type": "xp", "xp": xp})
            for i, spec in enumerate(q.rewards):
                r, _ = reward_snbt(q, i, spec, ch.act)
                d["rewards"].append(r)
            qs.append(d)
            lang[f"quest.{q.id}.title"] = q.title
            plain = q.plain if isinstance(q.plain, list) else [q.plain]
            lang[f"quest.{q.id}.quest_desc"] = ["&d&o" + lore[q.slug], "", *plain]
        chapter = {
            "default_hide_dependency_lines": False,
            "default_quest_shape": "",
            "filename": ch.slug,
            "group": groups.get(ch.group, ""),
            "icon": {"id": ch.icon},
            "id": ch.id,
            "order_index": order,
            "quest_links": [],
            "quests": qs,
        }
        if ch.images:
            chapter["images"] = ch.images
        (root / "chapters" / f"{ch.slug}.snbt").write_text(snbt(chapter) + "\n", encoding="utf-8")

    (root / "lang" / "en_us.snbt").write_text(snbt(lang) + "\n", encoding="utf-8")
    total = sum(len(c.quests) for c in Chapter.all)
    print(f"[quests] {len(Chapter.all)} chapters, {total} quests, {len(Table.all)} reward tables -> {root}")


def dump_outline():
    for ch in Chapter.all:
        print(f"## {ch.slug} | {ch.title}")
        for q in ch.quests:
            plain = " ".join(q.plain) if isinstance(q.plain, list) else q.plain
            print(f"{q.slug}|{q.title}|{plain}")


# ------------------------------------------------------------- content ----

MAIN = "The Path"
SIDE = "Side Chapters"
GUILD = "Builder's Guild"


def prologue():
    c = Chapter("prologue", "Prologue: Settling In", MAIN, "minecraft:campfire", 0, crate="hearthstone",
                plain="Start magic straight away. The rest of this page is home comforts, for whenever you want them.")
    c.q("welcome", "Welcome, Apprentice", "c",
        "This book is a signpost, not a checklist. Every chapter is open, so start wherever looks fun. A line"
        " between two quests means you really need the first one to do the second.",
        icon="ftbquests:book", shape="hexagon", size=1.5, rewards=["item:minecraft:bread*8"])
    c.q("ready", "Your Magic Starts Now", "c",
        "Turn to Act I, Thaumaturgy or any Act II path now. You need nothing from this chapter first. A book "
        "and a piece of rotten flesh, or a book and some lapis, already make your first magic guide.",
        icon="minecraft:enchanted_book", shape="hexagon", size=1.5, rewards=["loot:hearthstone"])
    # Home comforts, all optional.
    c.branch(1)
    c.q("crafting_table", "A Place to Work", "i:minecraft:crafting_table", "Craft a crafting table.")
    c.q("iron_tools", "Iron in Hand", "a:minecraft:story/iron_tools", "Craft an iron pickaxe.", deps="crafting_table",
        icon="minecraft:iron_pickaxe", rewards=["loot:hearthstone"])
    c.q("sleep", "Rest Well", "a:minecraft:adventure/sleep_in_bed", "Sleep in a bed to set your spawn.",
        icon="minecraft:red_bed")
    c.branch(2)
    c.q("flint_knife", "A Cook's Knife", "i:farmersdelight:flint_knife", "Craft a Farmer's Delight knife.")
    c.q("cutting_board", "The Cutting Board", "i:farmersdelight:cutting_board",
        "Craft a cutting board. Use a knife on items placed on it.")
    c.q("cooking_pot", "The Cooking Pot", "i:farmersdelight:cooking_pot",
        "Craft a cooking pot and place it over a fire or heat source.")
    c.q("vegetable_soup", "Something Warm", "i:farmersdelight:vegetable_soup", "Cook a bowl of vegetable soup.",
        deps="cooking_pot",
        rewards=["item:farmersdelight:straw*16"])
    c.branch(-1)
    c.q("warp_stone", "A Stone That Remembers", "i:waystones:warp_stone",
        "A goal for later: it takes four ender pearls, four amethyst shards and an emerald. "
        "A warp stone takes you to any waystone you have found.")
    c.q("waystone", "Waystone", "i:waystones:waystone",
        "Craft a waystone from a warp stone. You can also use the ones you find in the world for free.",
        deps="warp_stone",
        rewards=["item:waystones:warp_scroll*2"])
    c.branch(-2)
    c.q("team", "Gather Your Coven", "c",
        "Open the FTB Teams screen (the team button in your inventory) and make or join a team. "
        "Quest progress is shared per team.", icon="minecraft:white_banner")
    c.q("claim", "Stake Your Claim", "c",
        "Open the map (M) and claim the chunks around your base. Claimed land is safe from griefing and "
        "explosions.", icon="minecraft:filled_map")
    c.q("minimap", "Read the Map", "c",
        "Your minimap is in the corner. Press M for the full map, and add a waypoint at home.",
        icon="minecraft:compass")
    c.q("corpse", "Death Is Not the End", "c",
        "When you die, your items stay in a corpse where you fell. Walk back and open it to get them.",
        icon="minecraft:skeleton_skull")
    c.branch(3)
    c.q("hostility_detector", "Sense the Danger", "i:l2hostility:hostility_detector",
        "Craft a Hostility Detector. It shows how dangerous the mobs in this chunk are.")
    c.q("hostility_orb", "Calm the Town", "i:l2hostility:hostility_orb",
        "Get a Hostility Orb. You can't craft it: mobs drop one as a reward when your own difficulty level "
        "goes up. Use it to clear the difficulty in the chunks around your town.",
        rewards=["loot:hearthstone"])
    c.branch(4)
    c.q("vr_tips", "Seeing in Two Worlds", "c",
        "Playing in VR? Start SteamVR before the game. ImmersiveMC lets you use crafting tables, furnaces "
        "and anvils with your hands. Not in VR? Tick this anyway.", icon="minecraft:ender_eye")
    c.q("immersive_craft", "Craft With Your Hands", "c",
        "In VR, reach into a crafting table and place items by hand. On desktop, tick this box.",
        icon="minecraft:crafting_table")
    c.branch(-3)
    c.q("backpack", "Carry More", "i:sophisticatedbackpacks:backpack", "Craft a backpack.")
    c.branch(5)
    c.q("door", "A Proper Door", "i:mcwdoors:oak_cottage_door", "Craft an oak cottage door.")
    c.q("windows", "Light Through Glass", "i:mcwwindows:oak_four_window*4", "Craft four oak windows.")
    c.q("hearth_home", "Hearth and Home", "c",
        "Build a house with a door and windows from this chapter. Tick the box when it feels like home.",
        deps=["door", "windows"],
        icon="minecraft:campfire", shape="hexagon", size=1.5,
        rewards=["team:loot:hearthstone", "team:loot:guild"])
    for q in c.quests:
        q.optional = q.slug not in ("welcome", "ready")


def act1():
    c = Chapter("act1", "Act I: First Sparks", MAIN, "ars_nouveau:novice_spell_book", 1, crate="spark",
                plain="Try each school of magic in any order, and face the Twilight Forest when you like.")
    c.q("act1_start", "The First Spark", "c",
        "Four schools of magic wait for you. Try them in any order. To start you need a book and lapis (Ars "
        "Nouveau), a book and rotten flesh (Eidolon), a book, wooden slabs and fences (Iron's Spells), or a "
        "cauldron, iron and torches (Hexerei).", icon="minecraft:amethyst_shard", shape="hexagon", size=1.5)
    # Ars Nouveau
    c.branch(-3)
    c.q("worn_notebook", "A Worn Notebook", "i:ars_nouveau:worn_notebook",
        "Craft the Ars Nouveau guide, the Worn Notebook.")
    c.q("novice_book", "Novice Spell Book", "a:ars_nouveau:novice_spell_book",
        "Craft a Novice Spell Book.", icon="ars_nouveau:novice_spell_book", rewards=["loot:spark"])
    c.q("imbuement_chamber", "The Imbuement Chamber", "i:ars_nouveau:imbuement_chamber",
        "Craft an Imbuement Chamber.")
    c.q("source_gem", "Source", "i:ars_nouveau:source_gem*4",
        "Make source gems in an Imbuement Chamber, from amethyst or lapis.",
        deps="imbuement_chamber")
    c.q("source_jar", "Bottled Source", "i:ars_nouveau:source_jar", "Craft a Source Jar.")
    c.q("sourcelink", "Living Source", "i:ars_nouveau:agronomic_sourcelink",
        "Craft an Agronomic Sourcelink. Growing crops near it makes source.", deps="source_gem")
    c.q("scribes_table", "The Scribe's Table", "i:ars_nouveau:scribes_table",
        "Craft a Scribe's Table. Use it to learn new glyphs.")
    # Hexerei
    c.branch(-1)
    c.q("mixing_cauldron", "The Mixing Cauldron", "i:hexerei:mixing_cauldron",
        "Craft a Hexerei Mixing Cauldron.")
    c.q("drying_rack", "Herbs to Dry", "i:hexerei:herb_drying_rack", "Craft a Herb Drying Rack.")
    c.q("broom_brush", "A Broom's Bristles", "i:hexerei:broom_brush",
        "Brew a wet broom brush in the cauldron, then dry it on a rack.",
        deps=["mixing_cauldron", "drying_rack"])
    c.q("willow_broom", "Take to the Sky", "i:hexerei:willow_broom", "Craft a willow broom and fly.",
        deps="mixing_cauldron",
        rewards=["loot:spark"])
    c.q("pestle", "Grind and Crush", "i:hexerei:pestle_and_mortar", "Craft a Pestle and Mortar.",
        deps="mixing_cauldron")
    # Eidolon
    c.branch(1)
    c.q("codex", "The Codex", "i:eidolon_repraised:codex", "Craft Eidolon's Codex.")
    c.q("worktable", "The Worktable", "i:eidolon_repraised:worktable", "Craft an Eidolon Worktable.")
    c.q("athame", "The Athame", "i:eidolon_repraised:athame", "Craft an Athame.", deps="worktable")
    c.q("soul_shard", "A Fragment of Soul", "i:eidolon_repraised:soul_shard",
        "Collect a soul shard by slaying undead.", rewards=["loot:spark"])
    c.q("research_table", "Research", "i:eidolon_repraised:research_table",
        "Craft a Research Table. It needs Magic Candles, and their wax comes from Eidolon's Crucible (Occult "
        "Path).")
    # Iron's Spells
    c.branch(3)
    c.q("inscription_table", "The Inscription Table", "i:irons_spellbooks:inscription_table",
        "Craft an Inscription Table.")
    c.q("arcane_essence", "Arcane Essence", "i:irons_spellbooks:arcane_essence*8",
        "Gather arcane essence from mobs or by breaking down scrolls.")
    c.q("first_scroll", "Your First Scroll", "i:irons_spellbooks:scroll",
        "Find or craft any Iron's Spells scroll.",
        icon="irons_spellbooks:scroll")
    c.q("copper_spell_book", "A Copper Spell Book", "i:irons_spellbooks:copper_spell_book",
        "Craft a copper spell book and inscribe a spell into it.", rewards=["loot:spark"])
    # Thaumaturge has its own chapter; this only points there.
    c.branch(5)
    c.q("thaum_pointer", "A Fifth School", "c",
        "Thaumaturge has its own chapter, Thaumaturgy, just below Act I. It starts with vis crystals, which "
        "only grow in land nobody has explored yet.",
        icon="thaumaturge:thaumonomicon", optional=True)
    # Twilight Forest: the mod itself makes Naga, then Lich, open the rest.
    c.branch(0)
    c.q("tf_portal", "Into the Twilight", "d:twilightforest:twilight_forest",
        "Throw a diamond into a ring of flowers around water to open a Twilight Forest portal. Step through.",
        icon="minecraft:diamond")
    c.q("naga", "The Naga", "k:twilightforest:naga", "Slay the Naga in its courtyard.", deps="tf_portal",
        icon="twilightforest:naga_trophy", boss=True)
    c.q("lich", "The Lich", "k:twilightforest:lich", "Slay the Lich at the top of its tower.", deps="naga",
        icon="twilightforest:lich_trophy", boss=True)
    c.q("act1_end", "The Way Is Clear", "c",
        "The Naga and the Lich have fallen. The Twilight Forest now opens its swamp, its dark forest and its "
        "snowy forest to you.",
        deps="lich", icon="minecraft:nether_star", shape="hexagon", size=2.0, rewards=["choice:sampler"])


def path_chapter(slug, title, icon, plain):
    return Chapter(slug, title, MAIN, icon, 2, crate="path", plain=plain)


def cross(c, path, a_spec, a_title, b_spec, b_title):
    """Two item quests (one from each other path) and a hub that needs either."""
    c.q(f"{path}_cross_a", a_title, f"i:{a_spec}", "Bring one of these from another path. Either quest is enough.")
    c.q(f"{path}_cross_b", b_title, f"i:{b_spec}", "Bring one of these from another path. Either quest is enough.")
    c.q(f"{path}_cross", "A Bridge Between Paths", "c",
        "Finish either of the two quests before this one. Then tick the box.",
        deps=[f"{path}_cross_a", f"{path}_cross_b"], any_dep=True, icon="minecraft:chain", shape="diamond")


CROSS = {
    "arcane": "ars_nouveau:enchanting_apparatus",
    "occult": "malum:soul_stained_steel_ingot*4",
    "natural": "naturesaura:infused_iron*4",
}


def arcane():
    c = path_chapter("arcane", "Act II: The Arcane Path", "ars_nouveau:apprentice_spell_book",
                     "Ars Nouveau, Ars Elemental, Iron's Spells and Mahou Tsukai.")
    c.q("arcane_start", "The Arcane Path", "c",
        "Ars Nouveau, Iron's Spells and Mahou Tsukai live here. Each row is one mod, so pick the one that "
        "calls to you.",
        icon="ars_nouveau:source_gem", shape="hexagon", size=1.5)
    c.branch(-3)
    c.q("apprentice_book", "Apprentice Spell Book", "a:ars_nouveau:apprentice_spell_book",
        "Upgrade to an Apprentice Spell Book.", deps="novice_book", icon="ars_nouveau:apprentice_spell_book")
    c.q("arcane_core", "Arcane Core", "i:ars_nouveau:arcane_core",
        "Craft an Arcane Core. It takes source gems (see Act I).")
    c.q("arcane_pedestal", "Pedestals", "i:ars_nouveau:arcane_pedestal*4", "Craft four Arcane Pedestals.")
    c.q("enchanting_apparatus", "The Enchanting Apparatus", "i:ars_nouveau:enchanting_apparatus",
        "Craft an Enchanting Apparatus. Set it on an Arcane Core with pedestals around it.",
        rewards=["choice:cross_arcane"])
    c.q("ritual_brazier", "The Ritual Brazier", "i:ars_nouveau:ritual_brazier", "Craft a Ritual Brazier.",
        deps="arcane_pedestal")
    c.q("wilden_parts", "Trophies of the Wilden", ["i:ars_nouveau:wilden_horn", "i:ars_nouveau:wilden_spike",
                                                   "i:ars_nouveau:wilden_wing"],
        "Collect a horn, a spike and a wing from the Wilden.", icon="ars_nouveau:wilden_horn")
    c.q("wilden_summon", "Call the Chimera", "i:ars_nouveau:ritual_wilden_summon",
        "Craft the Ritual of Summon Wilden. With it, you can call the Wilden Chimera.")
    c.q("wilden_chimera", "The Wilden Chimera", "k:ars_nouveau:wilden_boss",
        "Perform the ritual with a horn, a spike and a wing added, and slay the Wilden Chimera it calls.",
        deps=["ritual_brazier", "wilden_parts", "wilden_summon"],
        icon="ars_nouveau:wilden_tribute", boss=True)
    c.q("archmage_book", "Archmage Spell Book", "a:ars_nouveau:archmage_spell_book",
        "Upgrade to an Archmage Spell Book. It takes the Chimera's tribute, a totem of undying and a nether "
        "star, so you will need to beat the Wither too.",
        deps=["apprentice_book", "wilden_chimera"], icon="ars_nouveau:archmage_spell_book", rewards=["loot:path"])
    c.branch(-4)
    c.q("starbuncle", "A Little Helper", "i:ars_nouveau:starbuncle_charm",
        "Get a Starbuncle charm. Starbuncles carry items between chests.", deps="enchanting_apparatus")
    c.q("wixie", "The Wixie", "i:ars_nouveau:wixie_charm", "Get a Wixie charm. Wixies craft for you.",
        deps="enchanting_apparatus")
    c.q("turret", "Spell Turret", "i:ars_nouveau:basic_spell_turret", "Craft a Basic Spell Turret.")
    c.q("relay", "Source Relay", "i:ars_nouveau:relay", "Craft a Source Relay to move source around.")
    c.branch(-2)
    c.q("fire_focus", "A Focus of Flame", "i:ars_elemental:lesser_fire_focus",
        "Craft a Lesser Fire Focus from Ars Elemental.")
    c.q("bangle", "The Bangle", "i:ars_elemental:base_bangle", "Craft a Bangle.", deps="enchanting_apparatus")
    c.q("curio_bag", "A Bag for Charms", "i:ars_elemental:curio_bag", "Craft a Curio Bag.")
    c.q("mark_of_mastery", "Mark of Mastery", "a:ars_nouveau:mark_of_mastery",
        "Earn the Mark of Mastery by imbuing the Chimera's tribute.",
        deps="wilden_chimera", icon="ars_nouveau:archmage_spell_book")
    # Iron's
    c.branch(0)
    c.q("arcane_anvil", "The Arcane Anvil", "i:irons_spellbooks:arcane_anvil", "Craft an Arcane Anvil.")
    c.q("scroll_forge", "The Scroll Forge", "i:irons_spellbooks:scroll_forge", "Craft a Scroll Forge.")
    c.q("uncommon_ink", "Better Ink", "i:irons_spellbooks:uncommon_ink*2",
        "Brew two bottles of uncommon ink in an Alchemist Cauldron.")
    c.q("blank_rune", "A Blank Rune", "i:irons_spellbooks:blank_rune", "Craft a blank rune.")
    c.q("arcane_ingot", "Arcane Ingot", "i:irons_spellbooks:arcane_ingot*2", "Craft two arcane ingots.")
    c.q("mithril", "Mithril", "i:irons_spellbooks:mithril_ingot", "Find mithril deep underground and smelt it.")
    c.q("iron_spell_book", "An Iron Spell Book", "i:irons_spellbooks:iron_spell_book",
        "Craft an iron spell book.")
    c.q("upgrade_orb", "Upgrade Orb", "i:irons_spellbooks:upgrade_orb",
        "Craft an upgrade orb to improve armour.", deps="arcane_ingot")
    c.q("catacombs", "Into the Catacombs", "a:irons_spellbooks:irons_spellbooks/enter_catacombs",
        "Find and enter the Catacombs.", icon="minecraft:skeleton_skull")
    c.q("dead_king", "The Dead King", "k:irons_spellbooks:dead_king",
        "Slay the Dead King in the depths of the Catacombs.",
        deps="catacombs", icon="irons_spellbooks:dead_king_phylactery",
        boss=True)
    # Mahou Tsukai
    c.branch(2)
    c.q("mahou_guide", "Mahou Tsukai", "i:mahoutsukai:guidebook", "Get the Mahou Tsukai guidebook.")
    c.q("mahou_mortar", "Mortar and Pestle", "i:mahoutsukai:mortar_and_pestle", "Craft a Mortar and Pestle.")
    c.q("powdered_diamond", "Diamond Dust", "i:mahoutsukai:powdered_diamond",
        "Grind a diamond into powder with a mortar and pestle or a hammer.")
    c.q("attuned_diamond", "An Attuned Diamond", "i:mahoutsukai:attuned_diamond", "Make an Attuned Diamond.")
    c.q("mahoujin", "Draw the Circle", "c",
        "Take a little damage, then press the Draw Mahoujin key to draw a circle in blood on the floor. Tick "
        "the box when you see it.")
    c.q("projection", "Projection", "i:mahoutsukai:scroll_projection",
        "Make a Projection scroll. Powdered diamond is the catalyst for this kind of magic.",
        deps="powdered_diamond")
    c.q("strengthening", "Reinforcement", "i:mahoutsukai:scroll_strengthening",
        "Make a Reinforcement scroll.")
    # The bridge and the final
    c.branch(5)
    cross(c, "arcane", CROSS["occult"], "Borrowed from the Occult", CROSS["natural"], "Borrowed from Nature")
    c.branch(0)
    c.q("arcane_final", "Master of the Arcane", "c",
        "You have mastered this path. Try another, or go and see what Act III holds.",
        deps=["archmage_book", "dead_king", "projection", "mark_of_mastery", "arcane_cross"],
        icon="ars_nouveau:archmage_spell_book", shape="hexagon", size=2.0, rewards=["team:loot:path"])


def occult():
    c = path_chapter("occult", "Act II: The Occult Path", "occultism:golden_sacrificial_bowl",
                     "Occultism, Malum, Goety and Eidolon.")
    c.q("occult_start", "The Occult Path", "c",
        "Occultism, Malum, Goety and Eidolon live here. Each row is one mod, so pick the one that calls to "
        "you.",
        icon="occultism:spirit_attuned_gem", shape="hexagon", size=1.5)
    # Occultism
    c.branch(-3)
    c.q("sacrificial_bowl", "The Sacrificial Bowl", "i:occultism:sacrificial_bowl",
        "Craft a Sacrificial Bowl.")
    c.q("white_chalk", "White Chalk", "i:occultism:chalk_white", "Craft white chalk to draw pentacles.")
    c.q("golden_bowl", "The Golden Bowl", "i:occultism:golden_sacrificial_bowl",
        "Craft a Golden Sacrificial Bowl. It sits at the centre of a ritual.", deps="sacrificial_bowl")
    c.q("attuned_gem", "Spirit-Attuned Gem", "i:occultism:spirit_attuned_gem", "Make a Spirit Attuned Gem.")
    c.q("foliot_book", "Bind a Foliot", "i:occultism:book_of_binding_foliot",
        "Craft a Book of Binding for a Foliot.")
    c.q("bound_foliot", "A Name Bound", "i:occultism:book_of_binding_bound_foliot",
        "Bind the Foliot's name into the book.", deps="foliot_book")
    c.q("lumberjack", "A Servant of Wood", "i:occultism:book_of_calling_foliot_lumberjack",
        "Craft a Book of Calling for a Foliot lumberjack.", deps="bound_foliot")
    c.q("storage_controller", "Dimensional Storage", "i:occultism:storage_controller",
        "Craft an Occultism Storage Controller.", deps=["golden_bowl", "white_chalk", "bound_foliot"])
    c.q("iesnium", "Iesnium", "i:occultism:iesnium_ingot", "Smelt an iesnium ingot.", deps="attuned_gem")
    c.q("afrit", "The Unbound Afrit", "k:occultism:afrit_wild",
        "Summon and slay a wild Afrit. The ritual takes an iesnium ingot.",
        deps=["golden_bowl", "white_chalk", "iesnium"], icon="occultism:afrit_essence", boss=True)
    c.q("afrit_essence", "Essence of Fire", "i:occultism:afrit_essence", "Collect Afrit essence.", deps="afrit")
    # Malum
    c.branch(-1)
    c.q("soulstone", "Raw Soulstone", "i:malum:raw_soulstone*4", "Mine four raw soulstone.")
    c.q("encyclopedia", "Encyclopedia Arcana", "i:malum:encyclopedia_arcana",
        "Craft Malum's Encyclopedia Arcana.", deps="soulstone")
    c.q("crude_scythe", "A Crude Scythe", "i:malum:crude_scythe",
        "Craft a crude scythe. Kills with it free spirits.",
        deps="soulstone")
    c.q("spirit_altar", "The Spirit Altar", "i:malum:spirit_altar",
        "Craft a Spirit Altar. It runs on spirits, which you free by killing with a scythe.",
        deps="soulstone")
    c.q("soul_stained_steel", "Soul-Stained Steel", "i:malum:soul_stained_steel_ingot*4",
        "Infuse four soul-stained steel ingots.", deps="spirit_altar", rewards=["choice:cross_occult"])
    c.q("hallowed_gold", "Hallowed Gold", "i:malum:hallowed_gold_ingot*4", "Infuse four hallowed gold ingots.",
        deps="spirit_altar")
    c.q("spirit_jar", "A Jar for Spirits", "i:malum:spirit_jar", "Craft a spirit jar.", deps="hallowed_gold")
    c.q("spirit_crucible", "The Spirit Crucible", "i:malum:spirit_crucible", "Craft a Spirit Crucible.",
        deps="spirit_altar")
    c.q("totem_base", "Runewood Totem", "i:malum:runewood_totem_base", "Craft a Runewood Totem Base.",
        deps="spirit_altar")
    c.q("gilded_ring", "A Gilded Ring", "i:malum:gilded_ring", "Craft a Gilded Ring.", deps="hallowed_gold")
    # Goety
    c.branch(1)
    c.q("cursed_infuser", "The Cursed Infuser", "i:goety:cursed_infuser", "Craft a Cursed Infuser.")
    c.q("dark_wand", "The Dark Wand", "i:goety:dark_wand", "Craft Goety's Dark Wand.")
    c.q("dark_altar", "The Dark Altar", "i:goety:dark_altar", "Craft a Dark Altar.")
    c.q("cursed_ingot", "Cursed Metal", "i:goety:cursed_ingot*4",
        "Craft four cursed ingots, in a Cursed Infuser or with a totem.")
    c.q("dark_robe", "Robes of Shadow", "i:goety:dark_robe", "Craft a dark robe.")
    c.q("blazing_focus", "A Burning Focus", "i:goety:blazing_focus", "Craft a Blazing Focus.",
        deps=["dark_altar", "cursed_ingot"])
    c.q("vizier", "The Vizier", "k:goety:vizier",
        "Slay the Vizier. Raid captains carry the summoning; Goety's guide shows how.",
        icon="minecraft:totem_of_undying", boss=True)
    # Eidolon
    c.branch(3)
    c.q("stone_altar", "A Stone Altar", "a:eidolon_repraised:stone_altar",
        "Build an Eidolon stone altar. You make it on the Worktable with a soul shard (see Act I).",
        icon="eidolon_repraised:stone_altar")
    c.q("crucible", "The Crucible", "i:eidolon_repraised:crucible", "Craft a Crucible.")
    c.q("arcane_gold", "Arcane Gold", "i:eidolon_repraised:arcane_gold_ingot*2", "Brew two arcane gold ingots.",
        deps="crucible")
    c.q("soul_enchanter", "The Soul Enchanter", "i:eidolon_repraised:soul_enchanter",
        "Craft a Soul Enchanter.", deps="arcane_gold")
    c.q("lesser_soul_gem", "A Lesser Soul Gem", "i:eidolon_repraised:lesser_soul_gem",
        "Craft a lesser soul gem.", deps="crucible")
    c.q("reaper_scythe", "The Reaper's Scythe", "i:eidolon_repraised:reaper_scythe",
        "Craft a Reaper Scythe on the Worktable (see Act I).")
    c.branch(5)
    cross(c, "occult", CROSS["arcane"], "Borrowed from the Arcane", CROSS["natural"], "Borrowed from Nature")
    c.branch(0)
    c.q("occult_final", "Master of the Occult", "c",
        "You have mastered this path. Try another, or go and see what Act III holds.",
        deps=["afrit_essence", "vizier", "spirit_crucible", "reaper_scythe", "occult_cross"],
        icon="malum:spirit_altar", shape="hexagon", size=2.0, rewards=["team:loot:path"])


def natural():
    c = path_chapter("natural", "Act II: The Natural Path", "naturesaura:nature_altar",
                     "Nature's Aura, Hexerei, Enchanted: Witchcraft and Theurgy.")
    c.q("natural_start", "The Natural Path", "c",
        "Nature's Aura, Hexerei, Enchanted and Theurgy live here. Each row is one mod, so pick the one that "
        "calls to you.",
        icon="naturesaura:gold_leaf", shape="hexagon", size=1.5)
    # Nature's Aura
    c.branch(-3)
    c.q("na_book", "Book of Natural Aura", "a:naturesaura:get_book", "Get the Nature's Aura book.",
        icon="naturesaura:book")
    c.q("gold_fiber", "Golden Fibre", "i:naturesaura:gold_fiber*4", "Make four gold fibres.")
    c.q("gold_leaf", "Golden Leaves", "i:naturesaura:gold_leaf*4", "Collect four golden leaves.", deps="gold_fiber")
    c.q("wood_stand", "Wooden Stands", "i:naturesaura:wood_stand*4", "Craft four Wooden Stands.", deps="gold_leaf")
    c.q("nature_altar", "The Natural Altar", "i:naturesaura:nature_altar", "Build a Natural Altar.", deps="wood_stand")
    c.q("infused_iron", "Infused Iron", "i:naturesaura:infused_iron*4", "Infuse four iron ingots at the altar.",
        deps="nature_altar",
        rewards=["choice:cross_natural"])
    c.q("eye", "The Environmental Eye", "i:naturesaura:eye", "Craft an Environmental Eye to see the aura.",
        deps="wood_stand")
    c.q("flower_generator", "A Garden of Aura", "i:naturesaura:flower_generator",
        "Craft a Flowery Generator. Flowers nearby feed the aura.", deps="infused_iron")
    c.q("offering_table", "The Offering Table", "i:naturesaura:offering_table", "Craft an Offering Table.",
        deps="infused_iron")
    c.q("sky_ingot", "Ingot of the Sky", "i:naturesaura:sky_ingot", "Make a sky ingot at the Offering Table.",
        deps="offering_table")
    c.q("conversion_catalyst", "Conversion Catalyst", "i:naturesaura:conversion_catalyst",
        "Craft a Conversion Catalyst.", deps="sky_ingot")
    # Hexerei
    c.branch(-1)
    c.q("book_of_shadows", "Book of Shadows", "i:hexerei:book_of_shadows", "Craft a Book of Shadows.")
    c.q("selenite", "Selenite", "i:hexerei:selenite_shard*4", "Mine four selenite shards.")
    c.q("crystal_ball", "The Crystal Ball", "i:hexerei:crystal_ball",
        "Craft a Crystal Ball in the Mixing Cauldron (see Act I).")
    c.q("crow_ankh", "The Crow's Ankh", "i:hexerei:crow_ankh_amulet",
        "Craft a Crow Ankh Amulet in the Mixing Cauldron (see Act I).")
    c.q("blood_sigil", "A Sigil of Blood", "i:hexerei:blood_sigil",
        "Craft a Blood Sigil in the Mixing Cauldron (see Act I).")
    c.q("sage_bundle", "Burning Sage", "i:hexerei:dried_sage_bundle",
        "Dry a sage bundle on a Herb Drying Rack (see Act I).")
    # Enchanted
    c.branch(1)
    c.q("witch_oven", "The Witch's Oven", "i:enchanted:witch_oven", "Craft a Witch's Oven.")
    c.q("witch_altar", "The Witch's Altar", "i:enchanted:altar", "Build an Enchanted altar.",
        deps="witch_oven")
    c.q("distillery", "The Distillery", "i:enchanted:distillery", "Craft a Distillery.", deps="witch_oven")
    c.q("kettle", "The Kettle", "i:enchanted:kettle",
        "Craft a Kettle. All Enchanted brewing happens here: fill it with a bucket of water, put a fire, campfire or "
        "lava underneath, then drop ingredients in one at a time, in recipe order.")
    c.q("witch_cauldron", "The Witch's Cauldron", "i:enchanted:witch_cauldron",
        "Decoration only for now: Enchanted is reworking this block, so it holds no water and brews nothing. Use the "
        "Kettle instead. To make one, use Anointing Paste on a normal cauldron, then pick it up with a pickaxe.",
        optional=True)
    c.q("ritual_chalk", "Ritual Chalk", "i:enchanted:ritual_chalk", "Craft ritual chalk.", deps="distillery")
    c.q("mutandis", "Mutandis", "i:enchanted:mutandis*4", "Brew four Mutandis.", deps=["witch_oven", "kettle"])
    c.q("poppet", "A Poppet", "i:enchanted:poppet", "Craft a poppet.", deps="witch_oven")
    c.q("enchanted_broom", "The Enchanted Broom", "i:enchanted:enchanted_broomstick",
        "Brew flying ointment in the Kettle, then infuse a broom with it in a chalk circle.",
        deps=["ritual_chalk", "witch_altar", "kettle"])
    c.q("attuned_stone", "A Charged Stone", "i:enchanted:attuned_stone_charged",
        "Charge an Attuned Stone in a chalk circle.",
        deps=["ritual_chalk", "witch_altar"])
    # Theurgy
    c.branch(3)
    c.q("divination_rod", "The Divination Rod", "i:theurgy:divination_rod_t1",
        "Craft a basic divination rod. It finds ores for you.")
    c.q("calcination_oven", "Calcination", "i:theurgy:calcination_oven", "Craft a Calcination Oven.")
    c.q("liquefaction", "Liquefaction", "i:theurgy:liquefaction_cauldron", "Craft a Liquefaction Cauldron.")
    c.q("distiller", "The Distiller", "i:theurgy:distiller", "Craft a Theurgy Distiller.")
    c.q("incubator", "The Incubator", "i:theurgy:incubator", "Craft an Incubator.")
    c.q("mercury", "Mercury", "i:theurgy:mercury_shard*8",
        "Make eight mercury shards in the Distiller.",
        deps="distiller")
    # The boss. The Natural mods have no boss of their own, so the
    # Twilight Forest's Minoshroom stands in.
    c.branch(5)
    cross(c, "natural", CROSS["arcane"], "Borrowed from the Arcane", CROSS["occult"], "Borrowed from the Occult")
    c.branch(-5)
    c.q("minoshroom", "The Minoshroom", "k:twilightforest:minoshroom",
        "Find the Labyrinth in the Twilight Forest swamp and slay the Minoshroom. The swamp drains you "
        "until you have beaten the Lich.", deps="lich",
        icon="twilightforest:minoshroom_trophy", boss=True)
    c.branch(0)
    c.q("natural_final", "Master of the Wild", "c",
        "You have mastered this path. Try another, or go and see what Act III holds.",
        deps=["sky_ingot", "minoshroom", "enchanted_broom", "mercury", "crystal_ball", "natural_cross"],
        icon="naturesaura:nature_altar", shape="hexagon", size=2.0, rewards=["team:loot:path"])


def act3():
    c = Chapter("act3", "Act III: Ascendant", MAIN, "apotheosis:gem", 3, crate="ascendant",
                plain="Gems, relics, new skies and deep places. Harder fights, all open.")
    c.q("act3_start", "Ascendant", "c",
        "Relics, gems, new skies and deep places. These fights hit harder than Acts I and II, but nothing "
        "here is locked, so come when you feel ready.",
        icon="minecraft:nether_star", shape="hexagon", size=2.0)
    # Gems and relics
    c.branch(-4)
    c.q("gem", "A Gem", "i:apotheosis:gem", "Find any Apotheosis gem.")
    c.q("gem_cutting", "The Gem Cutting Table", "i:apotheosis:gem_cutting_table",
        "Craft a Gem Cutting Table.")
    c.q("socketing", "Sockets", "i:apotheosis:sigil_of_socketing", "Get a Sigil of Socketing.")
    c.q("augmenting", "Augmenting", "i:apotheosis:augmenting_table",
        "Craft an Augmenting Table. It takes a nether star and a pearl from salvaging mythic gear.")
    c.q("reforging", "Reforging", "i:apotheosis:reforging_table",
        "Craft a Reforging Table. It takes a netherite ingot and sands from salvaging epic gear.")
    c.q("salvaging", "Salvaging", "i:apotheosis:salvaging_table", "Craft a Salvaging Table.")
    c.q("enhancement", "Enhancement", "i:apotheosis:sigil_of_enhancement", "Get a Sigil of Enhancement.")
    c.branch(-3)
    c.q("hellshelf", "Hellshelves", "i:apothic_enchanting:hellshelf*4",
        "Craft four Hellshelves for stronger enchanting.")
    c.q("seashelf", "Seashelves", "i:apothic_enchanting:seashelf*4", "Craft four Seashelves.")
    c.branch(-2)
    c.q("researching_table", "Study the Relics", "c",
        "Relics turn up in chests as you explore. Hover over one and read what it can do. Tick the box when "
        "you have found your first.")
    c.q("magic_mirror", "The Magic Mirror", "i:relics:magic_mirror", "Find a Magic Mirror relic.")
    c.q("roller_skates", "Roller Skates", "i:relics:roller_skates", "Find a pair of Roller Skates.")
    c.q("relic_xp", "Relic Experience", "c",
        "Relics grow as you use them. Wear one until it gains a level, then tick the box.")
    # Skyward
    c.branch(0)
    c.q("aether", "Into the Aether", "d:aether:the_aether",
        "Build a glowstone portal and light it with water. Enter the Aether.",
        icon="minecraft:glowstone")
    c.q("zanite", "Zanite", "a:aether:zanite", "Mine zanite.", deps="aether", icon="aether:zanite_gemstone")
    c.q("aether_altar", "The Altar", "a:aether:craft_altar",
        "Craft an Altar. It takes zanite.",
        deps="zanite",
        icon="aether:altar")
    c.q("slider", "The Slider", "k:aether:slider", "Defeat the Slider in a bronze dungeon.", deps="aether",
        icon="aether:bronze_dungeon_key", boss=True)
    c.q("valkyrie_queen", "The Valkyrie Queen", "k:aether:valkyrie_queen",
        "Defeat the Valkyrie Queen in a silver dungeon.",
        deps="aether", icon="aether:silver_dungeon_key", boss=True)
    c.q("sun_spirit", "The Sun Spirit", "k:aether:sun_spirit", "Defeat the Sun Spirit in a gold dungeon.",
        deps="aether",
        icon="aether:gold_dungeon_key", boss=True)
    c.branch(1)
    c.q("deep_aether", "The Deep Aether", "a:deep_aether:explore_aether",
        "Explore the Deep Aether's new biomes.", deps="aether", icon="deep_aether:skyjade")
    c.q("brass_dungeon", "The Brass Dungeon", "a:deep_aether:brass_dungeon",
        "Defeat the boss of a brass dungeon.",
        deps="aether",
        icon="minecraft:bell")
    c.q("aether_champion", "Aether Champion", "a:deep_aether:aether_champion",
        "Defeat every Aether boss without taking a hit.",
        deps=["slider", "valkyrie_queen", "sun_spirit", "brass_dungeon"], icon="minecraft:golden_sword")
    # The depths
    c.branch(2)
    c.q("warden", "The Warden", "k:minecraft:warden", "Slay a Warden.", icon="minecraft:sculk_shrieker",
        boss=True)
    c.q("heart_of_deep", "Heart of the Deep", "i:deeperdarker:heart_of_the_deep",
        "Collect a Heart of the Deep. The Warden drops it.",
        deps="warden")
    c.q("otherside", "The Otherside", "d:deeperdarker:otherside",
        "Find an Ancient City and use a Heart of the Deep on its portal frame. Step through to the Otherside.",
        deps="heart_of_deep",
        icon="minecraft:sculk")
    c.q("echo_shard", "Reinforced Echo", "i:deeperdarker:reinforced_echo_shard",
        "Craft a reinforced echo shard. It takes a carapace from the Warden.",
        deps="warden")
    c.branch(3)
    c.q("cornelia", "Captain Cornelia", "k:aquamirae:captain_cornelia",
        "Slay Captain Cornelia on the frozen seas.", icon="minecraft:trident", boss=True)
    c.q("maze_mother", "The Maze Mother", "k:aquamirae:maze_mother", "Slay the Maze Mother.",
        icon="minecraft:prismarine_crystals", boss=True)
    c.branch(4)
    c.q("undergarden", "The Undergarden", "d:undergarden:undergarden",
        "Light a portal of stone bricks with a catalyst. Enter the Undergarden.",
        icon="minecraft:stone_bricks")
    c.q("forgotten_guardian", "The Forgotten Guardian", "k:undergarden:forgotten_guardian",
        "Slay a Forgotten Guardian in the Catacombs.", deps="undergarden", icon="minecraft:iron_block", boss=True)
    # Rising bosses
    c.branch(5)
    for slug, ent, title, plain, icon in [
        ("bfb_pirate", "pirate_captain", "The Pirate Captain", "Slay the Pirate Captain.", "minecraft:spyglass"),
        ("bfb_kraken", "kraken", "The Kraken", "Slay the Kraken.", "minecraft:ink_sac"),
        ("bfb_sandworm", "sandworm", "The Sandworm", "Slay the Sandworm.", "minecraft:sand"),
        ("bfb_yeti", "yeti", "The Yeti", "Slay the Yeti.", "minecraft:snow_block"),
        ("bfb_underworld", "underworld_knight", "The Underworld Knight", "Slay the Underworld Knight.",
         "minecraft:netherite_sword"),
        ("bfb_dragon", "infernal_dragon", "The Infernal Dragon", "Slay the Infernal Dragon.",
         "minecraft:dragon_head"),
    ]:
        c.q(slug, title, f"k:block_factorys_bosses:{ent}", plain + " Bosses'Rise lairs hold it.",
            icon=icon, boss=True)
    # The gate
    c.branch(-6)
    c.q("gate_minoshroom", "The Labyrinth", "k:twilightforest:minoshroom",
        "Slay the Minoshroom in its Labyrinth. After it, the fire swamp stops burning you.",
        deps="lich",
        icon="twilightforest:minoshroom_trophy", boss=True)
    c.q("hydra", "The Hydra", "k:twilightforest:hydra", "Slay the Hydra in the fire swamp.", deps="gate_minoshroom",
        icon="twilightforest:hydra_trophy", boss=True)
    c.q("knight_phantom", "The Knight Phantoms", "k:twilightforest:knight_phantom*6",
        "Slay the six Knight Phantoms in the Dark Forest stronghold.",
        deps="lich", icon="twilightforest:knight_phantom_trophy",
        boss=True)
    c.q("ur_ghast", "The Ur-Ghast", "k:twilightforest:ur_ghast", "Slay the Ur-Ghast in the Dark Tower.",
        deps="knight_phantom",
        icon="twilightforest:ur_ghast_trophy", boss=True)
    c.q("wither", "The Wither", "k:minecraft:wither",
        "Summon and slay the Wither. The skulls come from wither skeletons in a Nether fortress.",
        icon="minecraft:wither_skeleton_skull", boss=True)
    c.q("act3_end", "The Last Door", "c",
        "The Twilight's hardest gates and the Wither are behind you. The Cataclysm is next, if you want it.",
        deps=["ur_ghast", "hydra", "wither"],
        icon="minecraft:nether_star", shape="hexagon", size=2.0, rewards=["team:loot:ascendant"])


def finale():
    c = Chapter("finale", "Finale: The Cataclysm", MAIN, "cataclysm:music_disc_ignis", 4, crate="cataclysm",
                plain="The greatest foes in this world. Each kill earns a title.")
    c.q("finale_start", "The Cataclysm", "c",
        "The greatest foes in this world, and each one gives a title. Pick any of them.",
        icon="minecraft:nether_star", shape="hexagon", size=2.0)
    c.q("ender_dragon", "The Ender Dragon", "k:minecraft:ender_dragon", "Slay the Ender Dragon.",
        icon="minecraft:dragon_egg", boss=True, rewards=[title_tag("Dragonsbane")])
    bosses = [
        ("ignis", "ignis", "Burning Arena", "cataclysm:music_disc_ignis", "Slayer of Ignis"),
        ("harbinger", "the_harbinger", "Ancient Factory", "cataclysm:music_disc_the_harbinger",
         "Bane of the Harbinger"),
        ("leviathan", "the_leviathan", "Sunken City", "cataclysm:music_disc_the_leviathan", "Leviathan's End"),
        ("ender_guardian", "ender_guardian", "Ruined Citadel", "cataclysm:music_disc_ender_guardian",
         "Breaker of the Guardian"),
        ("monstrosity", "netherite_monstrosity", "Soul Black Smith", "cataclysm:music_disc_netherite_monstrosity",
         "Monster Hunter"),
        ("maledictus", "maledictus", "Frosted Prison", "cataclysm:music_disc_maledictus", "Curse Breaker"),
        ("ancient_remnant", "ancient_remnant", "Cursed Pyramid", "cataclysm:music_disc_ancient_remnant",
         "Tomb Raider"),
        ("scylla", "scylla", "Acropolis", "cataclysm:music_disc_scylla", "Stormcaller"),
    ]
    for i, (slug, ent, where, icon, tag) in enumerate(bosses):
        c.branch(-4 + i)
        title = ent.replace("the_", "The ").replace("_", " ").title()
        c.q(f"cata_{slug}", title, f"k:cataclysm:{ent}", f"Slay {title} in the {where}.",
            deps=["ender_dragon"] if slug == "ender_guardian" else [],
            icon=icon, boss=True, rewards=[title_tag(tag)])
    c.branch(5)
    c.q("alpha_yeti", "The Alpha Yeti", "k:twilightforest:alpha_yeti", "Slay the Alpha Yeti in its cave.",
        deps="lich", icon="twilightforest:alpha_yeti_trophy", boss=True,
        rewards=[title_tag("Yeti Tamer")])
    c.q("snow_queen", "The Snow Queen", "k:twilightforest:snow_queen",
        "Slay the Snow Queen in the Aurora Palace.",
        deps="alpha_yeti", icon="twilightforest:snow_queen_trophy", boss=True,
        rewards=[title_tag("Queenslayer")])
    c.branch(6)
    c.q("apostle", "The Apostle", "k:goety:apostle", "Slay Goety's Apostle in the Nether.",
        icon="minecraft:blaze_powder", boss=True, rewards=[title_tag("Heretic's Bane")])
    c.q("ender_keeper", "The Ender Keeper", "k:goety:ender_keeper", "Slay the Ender Keeper.",
        deps="ender_dragon", icon="minecraft:ender_eye", boss=True, rewards=[title_tag("Keeper's End")])
    c.q("heresiarch", "The Heresiarch", "k:goety:heresiarch", "Slay the Heresiarch.",
        icon="minecraft:wither_rose", boss=True, rewards=[title_tag("Last Heresy")])
    c.branch(0)
    c.q("capstone", "Archmage", "c", "Every boss in the Cataclysm has fallen. Tick the box to claim the title.",
        deps=["cata_" + b[0] for b in bosses] + ["snow_queen", "ender_keeper", "heresiarch"],
        icon="minecraft:nether_star", shape="heart", size=2.5,
        rewards=[title_tag("Archmage"), "team:loot:cataclysm", "item:minecraft:dragon_head"])


def builders_guild():
    c = Chapter("guild_s1", "Builder's Guild: Season 1", GUILD, "buildinggadgets2:gadget_building", "side",
                plain="Open-ended commissions. Build, then tick the box. No checks, no rush.")
    c.q("guild_join", "Join the Guild", "c",
        "Every commission here is optional, and you can do them in any order.",
        icon="minecraft:bricks", shape="hexagon", size=1.5, rewards=["choice:guild_tools"])
    commissions = [
        ("guild_well", "The Village Well", "Build a well for your town.", "minecraft:bucket"),
        ("guild_market", "Market Stalls", "Build three market stalls.", "minecraft:emerald"),
        ("guild_tower", "The Mage Tower", "Build a tower for your spell work, at least 30 blocks tall.",
         "minecraft:amethyst_block"),
        ("guild_library", "The Library", "Build a library with at least 30 bookshelves.", "minecraft:bookshelf"),
        ("guild_garden", "Herb Garden", "Build a walled herb garden.", "minecraft:flowering_azalea"),
        ("guild_bridge", "A Bridge", "Build a bridge across a river or ravine.", "minecraft:oak_planks"),
        ("guild_tavern", "The Tavern", "Build a tavern with a bar and seating.", "farmersdelight:cooking_pot"),
        ("guild_portal", "The Portal Hall", "Build a hall for your portals and waystones.",
         "minecraft:crying_obsidian"),
        ("guild_dock", "The Docks", "Build a dock with at least one boat.", "minecraft:oak_boat"),
        ("guild_statue", "A Statue", "Build a statue of anything you like.", "minecraft:calcite"),
        ("guild_lighthouse", "Lighthouse", "Build a lighthouse on the coast.", "minecraft:sea_lantern"),
        ("guild_greenhouse", "Greenhouse", "Build a glass greenhouse.", "minecraft:glass"),
        ("guild_stable", "Stables", "Build stables for your horses.", "minecraft:hay_block"),
        ("guild_skyship", "A Ship in the Sky", "Build an airship, docked high above your town.",
         "minecraft:white_wool"),
        ("guild_wonder", "A Wonder", "Build something your team is proud of. Anything at all.",
         "minecraft:beacon"),
    ]
    for i, (slug, title, plain, icon) in enumerate(commissions):
        c.branch((i % 5) - 2)
        rewards = ["team:loot:guild"]
        if slug == "guild_wonder":
            rewards.append("team:choice:guild_tools")
        c.q(slug, title, "c", plain + " Tick the box when done.", icon=icon,
            optional=True, rewards=rewards)


PICTURE_PATH = "magic_vr_pack:textures/school/{}.png"


def picture(name):
    """A description line that shows a drawing from pictures.py."""
    w, h = pictures.size(name)
    # 240 wide fits the quest window; a tall drawing is held to 130 high.
    scale = min(240 / w, 130 / h)
    return f"{{image:{PICTURE_PATH.format(name)} width:{round(w * scale)} height:{round(h * scale)} align:center}}"


def building_school():
    """Building lessons. Nothing here has a dependency: numbers show the order, not locks."""
    pictures.check()
    c = Chapter("guild_school", "Building School", GUILD, "minecraft:oak_stairs", "side",
                plain="Learn to make pretty buildings. All optional, nothing locked, no wrong answers.")

    def lesson(slug, title, icon, pos, why, steps, check, pic=None, caption=None, use=None, **kw):
        text = []
        if pic:
            text += [picture(pic), "&7" + caption, ""]
        text += ["&6&lWhy it works", why, "", "&6&lTry it"]
        text += [f"{i}. {s}" for i, s in enumerate(steps, 1)]
        text += ["", "&6&lCheck your work", check + " Then tick the box."]
        if use:
            text += ["", "&7Use it in the Builder's Guild: " + use]
        c.q(slug, title, "c", text, icon=icon, pos=pos, optional=True, **kw)

    c.q("school_start", "How the School Works", "c", [
        "You will build one plain cottage, then make it prettier one lesson at a time.",
        "",
        "&6&lRound quests, 1 to 12&r are the main course. Follow the numbers, or jump to any lesson you like.",
        "&6&lSquare quests&r are extra classes, in any order.",
        "&6&lDiamond quests&r show what the pack's building mods are good for.",
        "",
        "Most lessons have a picture: before on the left, after on the right. "
        "Any blocks will do, so swap in whatever you have.",
        "",
        "Nothing here is needed for the season's commissions or for any other chapter.",
    ], icon="minecraft:writable_book", pos=(0, 0), shape="hexagon", size=1.5, optional=True)

    # The main course runs along the top row, then back along the second.
    def step(n):
        return (2 + (n - 1) * 1.5, -0.75) if n <= 6 else (2 + (12 - n) * 1.5, 0.75)

    lesson("school_box", "1. A Plain Box", "minecraft:oak_planks", step(1),
           "Everyone's first house is a box. Build one on purpose, and you can see what each lesson changes.",
           ["Pick a flat spot with room to walk all the way round.",
            "Build a plank box 9 wide, 7 deep and 4 high, with a flat roof.",
            "Put a door in the middle of a long side, and a window on each side of it.",
            "Take a screenshot with F2. You will want it for lesson 12."],
           "It should look a bit boring. That is the point.",
           pic="box", caption="Your starting point.")
    lesson("school_shape", "2. Break the Box", "minecraft:white_wool", step(2),
           "People notice a building's outline before anything else. An L or T shape has corners, shadows "
           "and more than one roof, so it looks interesting before you add any detail.",
           ["Mark a small extra room on the ground with wool, about 5 wide and 3 deep.",
            "Join it to one end of the back wall, not the middle.",
            "Build it one block lower than the main house, so the roofs sit at two heights.",
            "Open the wall between them."],
           "Walk round it. At least two sides should no longer be one flat rectangle.",
           pic="shape", caption="Seen from above. Left: a rectangle. Right: an L shape.",
           use="Market Stalls, The Tavern.")
    lesson("school_palette", "3. Choose Three Blocks", "minecraft:painting", step(3),
           "Too many blocks look noisy, and a single block looks flat. Three that contrast gently look planned. "
           "Aim for about 60% wall, 30% frame and 10% accent.",
           ["Pick a wall block that is light and plain, such as calcite, birch planks or white terracotta.",
            "Pick a darker frame block, such as spruce or dark oak logs.",
            "Pick one accent for small things like shutters, such as blue or purple wood.",
            "Place all three in a little pile and step back. Swap any that fight each other.",
            "Rebuild your walls in the wall block."],
           "Squint at the pile. You should still be able to tell wall from frame.",
           pic="palette", caption="Left: a bit of everything. Right: light walls, dark frame, blue accent.",
           rewards=["team:loot:guild"])
    lesson("school_frame", "4. Posts and Beams", "minecraft:stripped_spruce_log", step(4),
           "Real houses have a skeleton. Posts and beams cut a big blank wall into small panels, "
           "and small panels are much easier to make pretty.",
           ["Put a log post at every corner.",
            "Put a post on each side of the door.",
            "Lay logs sideways along the top of the walls as a beam.",
            "On other long walls, add a post every 3 or 4 blocks."],
           "No plain stretch of wall should be wider than 4 blocks.",
           pic="frame", caption="Left: one blank wall. Right: the same wall in three panels.",
           use="The Tavern, Stables.")
    lesson("school_depth", "5. Add Depth", "minecraft:oak_trapdoor", step(5),
           "This is the lesson that changes the most. A flat wall has no shadows. "
           "Move parts of it one block in or out, and the light does the decorating for you.",
           ["Move your posts and beams one block outwards, so they stand in front of the wall.",
            "Leave the wall where it is. It now sits back in the shade.",
            "Put a trapdoor on each side of a window, as shutters.",
            "Under the window, add a flower box: a dirt block with trapdoors round it and a flower on top."],
           "Look along the wall from the corner. You should see at least three layers.",
           pic="depth", caption="Left: all in one layer. Right: frame out, wall back, window deeper still.",
           use="every commission. Start here if you only do one lesson.", size=1.25)
    lesson("school_base", "6. A Heavy Base", "minecraft:cobblestone", step(6),
           "Buildings look right when the heavy materials are at the bottom and the light ones are on top. "
           "A stone base also hides the hard line where the wall meets the grass.",
           ["Swap the lowest row of the outer walls for stone or cobblestone.",
            "Bring that row out level with your posts.",
            "Put stone stairs against it in a few places.",
            "On a slope, carry the stone down until it meets the ground everywhere."],
           "Nothing should look as if it is floating or was dropped on the grass.",
           pic="base", caption="Left: walls straight into the ground. Right: a stone base that sticks out.",
           use="The Mage Tower, Lighthouse.", rewards=["team:loot:guild"])
    lesson("school_roof", "7. A Proper Roof", "minecraft:dark_oak_stairs", step(7),
           "The roof is often the biggest thing you see. A steep roof that hangs over the walls gives "
           "a cottage its shape and throws a shadow on the wall below.",
           ["Take off the flat roof.",
            "Start with a row of stairs one block outside the left wall, and one outside the right wall.",
            "Go up one and in one with each row until the two sides meet. Finish the ridge with slabs.",
            "Fill the triangle above the door, and the one at the back, with your wall block. Add a small window.",
            "Edge the roof with a second, darker wood.",
            "Do the same for the small room, one block lower."],
           "The roof should stick out past the wall on every side, and be at least as tall as the walls.",
           pic="roof", caption="The front of the house. Left: a flat lid. Right: a steep roof with an overhang.",
           use="Market Stalls, The Village Well.", size=1.25)
    lesson("school_windows", "8. Windows and Doors", "minecraft:glass_pane", step(8),
           "The eye likes a pattern. Windows that line up look calm, and scattered ones look like mistakes.",
           ["Line up the tops of all the windows on one floor.",
            "Put the same gap between them, and centre each one between two posts.",
            "Use glass panes instead of glass blocks. They sit deeper in the wall.",
            "Give every window a frame: shutters at the sides, a slab or stair above, or a flower box below.",
            "Make the front door special with a step, a small roof over it and a light."],
           "A visitor should know at once which door is the front door.",
           pic="windows", caption="Left: scattered. Right: lined up, evenly spaced and framed.",
           use="The Library, Greenhouse.")
    lesson("school_texture", "9. Mix Your Textures", "minecraft:mossy_cobblestone", step(9),
           "A big area of one block looks like wallpaper. A few near-matches make it look old and handmade. "
           "Keep the colours close, or it turns into a chessboard.",
           ["Find two blocks close in colour to your base, such as andesite and stone bricks.",
            "Swap about one block in five.",
            "Place them in uneven clumps of 2 to 4. Never use every other block.",
            "Put the darker and mossier ones low down, and the cleaner ones higher up.",
            "Leave most of the wall panels plain. The eye needs a rest."],
           "From 20 blocks away you should notice a texture, not single blocks.",
           pic="texture", caption="Left: every other block. Right: clumps that get darker towards the ground.",
           use="The Mage Tower, A Bridge.", rewards=["team:loot:guild"])
    lesson("school_light", "10. Light It Well", "minecraft:lantern", step(10),
           "Torches all over a wall spoil the work you just did. A few warm lights in chosen places "
           "make a house look lived in.",
           ["Hang lanterns under the roof edge or on a fence post by the door.",
            "Hide brighter blocks, such as glowstone, under carpet or behind stairs.",
            "Light the inside so the windows glow at night.",
            "Take down the torches you no longer need.",
            "Visit at night and look for dark corners. Most monsters only appear in complete darkness."],
           "It should look better at night than it does by day.",
           pic="light", caption="Left: torches everywhere. Right: two lanterns under the roof edge.",
           use="The Docks, Lighthouse.")
    lesson("school_ground", "11. Settle It In", "minecraft:flowering_azalea", step(11),
           "A house on a bare lawn looks like a toy on a table. "
           "Paths and plants tie it to the land around it.",
           ["Make a path to the door, 2 or 3 blocks wide. Let it curve, and leave the edges ragged.",
            "Mix the path from path blocks, coarse dirt and gravel.",
            "Put bushes at the corners of the house. Leaf blocks work well.",
            "Group flowers in patches instead of rows.",
            "Add one sign of life, such as a woodpile, a cart, a fence or a vegetable patch."],
           "Look for long straight lines where the house meets the grass. Break up any you find.",
           pic="ground", caption="Seen from above. Left: a bare lawn. Right: a path, bushes and flowers.",
           use="Herb Garden, The Village Well.")
    lesson("school_compare", "12. Stand Back", "minecraft:spyglass", step(12),
           "Builders spend as much time looking as placing. "
           "A short list of questions finds the weak spot faster than guessing.",
           ["Walk 20 blocks away and look at the outline. Is it interesting?",
            "Squint. Can you still tell base, wall and roof apart?",
            "Find the biggest plain area. Add a window, a post or a bush there.",
            "Find the busiest area. Take something away.",
            "Take a screenshot from the same place as in lesson 1, and compare."],
           "Pick the one thing you like most and the one you would change next time. "
           "That is your next lesson.",
           pic="final", caption="Left: lesson 1. Right: the same cottage, eleven lessons later.",
           use="any commission you like. You are ready for all of them.",
           shape="hexagon", size=1.5, rewards=["choice:guild_tools", title_tag("Guild Builder")])

    def extra(n):
        return (0.5 + n * 1.5, 2.75)

    lesson("school_room", "Furnish a Room", "minecraft:red_bed", extra(0),
           "Empty rooms feel wrong because they are usually too big. "
           "Give each corner a job, and the room fills itself.",
           ["Split the room into zones, such as sleeping, reading and cooking.",
            "Put furniture against the walls and keep the middle for walking.",
            "Lay a carpet to mark the main zone.",
            "Keep ceilings 3 or 4 blocks high, and add beams across them.",
            "Put something on the walls, such as shelves, paintings or a window with a plant."],
           "Stand in the doorway. You should be able to guess what the room is for.",
           pic="room", caption="Seen from above. Left: a bed in a box. Right: bed, books, rug and table.",
           use="The Library, The Tavern.", shape="square")
    lesson("school_details", "Small Details", "minecraft:flower_pot", extra(1),
           "Small things tell a story about who lives here. "
           "Many blocks make good props once you forget what they are for.",
           ["Build a chimney from bricks or stone, with a campfire hidden in the top for smoke.",
            "Try a trapdoor as a table edge, a shelf or a shutter.",
            "Try a barrel as a cupboard, and a fence with a pressure plate as a small table.",
            "Put stairs upside down under a roof edge or beam, as a bracket.",
            "Use odd numbers. Three pots look better than four."],
           "Each side of the house should have one thing worth a closer look. More than three is too many.",
           use="Market Stalls, The Tavern.", shape="square")
    lesson("school_circle", "Circles and Round Towers", "minecraft:stone_bricks", extra(2),
           "A round tower is one flat circle, repeated upwards. Get the first ring right and the rest is easy.",
           ["Mark a circle 9 blocks wide. Give it four straight sides of 5 blocks.",
            "Join the sides with one block on each diagonal.",
            "Build the ring straight up. Taller than it is wide looks best.",
            "Make the roof a cone: start one block wider than the tower, then use smaller and smaller rings.",
            "For other sizes, always use an odd width so there is a middle block."],
           "Look down from the top. The four sides should match.",
           pic="circle", caption="Left: the ring from above. Right: a tower built from it.",
           use="The Mage Tower, Lighthouse, The Village Well.", shape="square")
    lesson("school_arch", "Arches", "minecraft:stone_brick_stairs", extra(3),
           "Curves are rare in a world of cubes, so even a small arch looks clever.",
           ["Leave an opening with an odd width, such as 5 blocks.",
            "Fill in the two top corners with a full block each.",
            "Under each one, put an upside-down stair against the wall.",
            "Mark the middle of the top row with a different block, as the keystone.",
            "For a bridge, repeat the same arch and put a thick pillar between each pair."],
           "Both halves should mirror each other around the keystone.",
           pic="arch", caption="Left: a square hole. Right: the same hole with stepped corners.",
           use="A Bridge, The Portal Hall.", shape="square")
    lesson("school_village", "Make a Village Match", "minecraft:bell", extra(4),
           "A town looks good when its buildings are related but not identical. "
           "Share the materials, and change the shapes.",
           ["Agree on two blocks that every building will use, such as the roof wood and the base stone.",
            "Let each builder choose their own accent.",
            "Vary the heights, and give the town one tall landmark.",
            "Turn some houses sideways, and leave uneven gaps between them.",
            "Join them with one path, and widen it somewhere into a square."],
           "Look at the skyline from a hill. The roofs should go up and down.",
           pic="village", caption="Left: four copies in a row. Right: shared roofs, different shapes, one landmark.",
           use="Market Stalls, A Wonder.", shape="square")
    lesson("school_magic", "Make It Look Magical", "minecraft:amethyst_cluster", extra(5),
           "Magical buildings start with normal ones, then break one rule on purpose. "
           "The normal parts make the strange part stand out.",
           ["Make everything taller and thinner than it needs to be.",
            "Let an upper floor stick out one block past the floor below.",
            "Use a steep, pointed roof in a rich colour, such as purple or deep blue.",
            "Pick one glowing accent, such as amethyst, sea lanterns or candles, and repeat it in a few places.",
            "Break one rule: float a small island beside the tower, or hang crystals in the air."],
           "Only one part should look impossible. If everything floats, nothing is special.",
           pic="magic", caption="Left: a stone hut. Right: taller, wider at the top, with one floating piece.",
           use="The Mage Tower, The Portal Hall, A Ship in the Sky.", shape="square")
    lesson("school_copy", "Learn by Copying", "minecraft:filled_map", extra(6),
           "Every good builder learns by copying. Rebuilding something you like teaches you why you like it.",
           ["Find a building you like: a village house, a tavern in the wild or a picture online.",
            "Count it. How wide, how tall, how far does the roof stick out?",
            "Name its three main blocks.",
            "Rebuild one wall of it, just one, near your cottage.",
            "Change one thing to make it yours."],
           "Say out loud one trick you will steal for your next build.",
           use="A Statue, A Wonder.", shape="square")

    def tool(n):
        return (0.5 + n * 1.5, 4.5)

    lesson("school_variants", "More Kinds of Block", "rechiseled:chisel", tool(0),
           "Rechiseled and Chipped turn one block into many patterns of the same colour. "
           "That makes textures easy to mix, because the colours already match.",
           ["Craft a Rechiseled chisel and use it in your hand. Put a block in to see its patterns.",
            "Look up Chipped's workbenches in JEI by typing @chipped. Each one handles a kind of block.",
            "Pick two patterns of your base stone and mix them in, as in lesson 9."],
           "You should have to look closely to see where one pattern ends.", shape="diamond")
    lesson("school_ready", "Ready-Made Details", "minecraft:oak_door", tool(1),
           "Sometimes the right window or roof already exists. "
           "Macaw's mods, Handcrafted, Another Furniture and Supplementaries have hundreds.",
           ["In JEI, type @mcwroofs, @mcwwindows or @mcwdoors and browse.",
            "Try a Macaw's roof on the small room, and compare it with your stairs.",
            "Add furniture from Handcrafted or Another Furniture to one room.",
            "Choose one style and stay with it. Three styles of window on one wall is too many."],
           "The new pieces should still match the three blocks from lesson 3.", shape="diamond")
    lesson("school_framed", "Slopes and Odd Shapes", "framedblocks:framed_slope", tool(2),
           "FramedBlocks are empty shapes that take the look of any full block. "
           "Slopes, corners and thin panels let you round off edges that stairs leave jagged.",
           ["Look up @framedblocks in JEI and craft a few framed slopes.",
            "Place one, then use a normal block on it. It takes on that block's look.",
            "Use slopes for the edge of a roof, or to soften the top of an arch."],
           "The slope should look as if it is made of the block beside it.", shape="diamond")
    lesson("school_bits", "Carve Tiny Details", "chiselsandbits:chisel_iron", tool(3),
           "Chisels & Bits lets you carve one block into tiny pieces. "
           "It is slow, so save it for places people see up close.",
           ["Craft a chisel, and practise on a spare block.",
            "Carve a rune, a crest or a shop sign.",
            "Put it at eye level by a door."],
           "One carved block by the door does more than ten on the roof.", shape="diamond")
    lesson("school_effortless", "Build Faster", "effortlessbuilding:randomizer_tool", tool(4),
           "Effortless Building places lines, walls and mirrored halves for you. "
           "It saves time on big shapes, so you can spend it on details.",
           ["Open Options, Controls and search for Effortless Building to find its menu key.",
            "Open that menu and try placing a line, then a wall.",
            "Turn on the mirror and build half of an arch. The other half appears by itself.",
            "Turn the mirror off before you add plants and clutter. Those look best uneven."],
           "Check that the mirror is off when you finish, or you will build surprises elsewhere.", shape="diamond")

    # A painted trail joins the main course in reading order. It locks nothing.
    def trail(x, y, w, h):
        c.images.append({"x": D(x), "y": D(y), "width": D(w), "height": D(h), "rotation": D(0),
                         "image": "color:#8A6A3F", "order": -1})

    first, last = step(1)[0], step(6)[0]
    trail((first + last) / 2, step(1)[1], last - first, 0.12)
    trail(last, 0, 0.12, 1.5)
    trail((first + last) / 2, step(7)[1], last - first, 0.12)


def workshop():
    c = Chapter("workshop", "The Workshop", SIDE, "computercraft:computer_advanced", "side",
                plain="CC: Tweaked computers, turtles and peripherals.")
    c.q("computer", "A Computer", "i:computercraft:computer_normal", "Craft a computer.",
        shape="hexagon", size=1.5, rewards=["loot:tinker"])
    c.q("first_program", "Hello, World", "c",
        "Open the computer and type: print(\"Hello\"). Then type edit hello to write your first program.",
        deps="computer",
        icon="computercraft:disk")
    c.q("disk_drive", "A Disk Drive", "i:computercraft:disk_drive", "Craft a disk drive.")
    c.q("printer", "Printer", "i:computercraft:printer", "Craft a printer.")
    c.q("speaker", "Speaker", "i:computercraft:speaker", "Craft a speaker.")
    c.branch(-2)
    c.q("turtle", "A Turtle", "i:computercraft:turtle_normal", "Craft a turtle.", deps="computer")
    c.q("mining_turtle", "A Mining Turtle", "c",
        "Craft a turtle with a diamond pickaxe and run 'excavate 5'. Tick the box when it digs.", deps="turtle",
        icon="minecraft:diamond_pickaxe", rewards=["loot:tinker"])
    c.q("wireless_modem", "Wireless", "i:computercraft:wireless_modem_normal", "Craft a wireless modem.")
    c.q("pocket", "A Pocket Computer", "i:computercraft:pocket_computer_normal", "Craft a pocket computer.")
    c.q("monitor", "Monitors", "i:computercraft:monitor_advanced*4", "Craft four advanced monitors.")
    c.branch(2)
    c.q("peripheral_casing", "Peripheral Casing", "i:advancedperipherals:peripheral_casing",
        "Craft an Advanced Peripherals casing.")
    c.q("chat_box", "The Chat Box", "i:advancedperipherals:chat_box", "Craft a chat box.", deps="peripheral_casing")
    c.q("player_detector", "Player Detector", "i:advancedperipherals:player_detector",
        "Craft a player detector.", deps="peripheral_casing")
    c.q("env_detector", "Environment Detector", "i:advancedperipherals:environment_detector",
        "Craft an environment detector.", deps="peripheral_casing")
    c.q("inventory_manager", "Inventory Manager", "i:advancedperipherals:inventory_manager",
        "Craft an inventory manager.", deps="peripheral_casing")
    c.q("doorbell", "A Doorbell", "c",
        "Hook a chat box and a player detector to a computer. Make it announce visitors in chat.",
        icon="minecraft:bell", deps=["chat_box", "player_detector", "computer"], rewards=["loot:tinker"])
    c.branch(4)
    c.q("storage_terminal", "Storage Terminal", "i:toms_storage:storage_terminal",
        "Craft a Tom's Storage terminal.")
    c.q("inventory_connector", "Inventory Connector", "i:toms_storage:inventory_connector",
        "Craft an inventory connector.")
    c.q("inventory_cable", "Inventory Cable", "i:toms_storage:inventory_cable*16", "Craft 16 inventory cables.")
    c.q("crafting_terminal", "Crafting Terminal", "i:toms_storage:crafting_terminal",
        "Craft a crafting terminal.", deps="storage_terminal")
    c.q("dashboard", "Storage Dashboard", "c",
        "Show your storage on a monitor with a computer. Tick the box when it works.",
        deps=["crafting_terminal", "monitor", "inventory_manager"], icon="computercraft:monitor_advanced",
        shape="hexagon", rewards=["loot:tinker"])
    c.branch(-4)
    c.q("tp_gpu", "A Graphics Card", "i:toms_peripherals:gpu", "Craft a Tom's Peripherals GPU.")
    c.q("tp_monitor", "A Bigger Screen", "i:toms_peripherals:monitor*4",
        "Craft four Tom's monitors. Each one takes an advanced monitor.",
        deps="monitor")
    c.q("tp_keyboard", "Keyboard", "i:toms_peripherals:keyboard", "Craft a keyboard.")


def atlas():
    c = Chapter("atlas", "Explorer's Atlas", SIDE, "explorerscompass:explorerscompass", "side",
                plain="Structures, dimensions and the loot inside them.")
    c.q("atlas_start", "An Explorer's Life", "c",
        "The world is bigger than it looks. Pick any trail here and follow it.",
        icon="minecraft:filled_map", shape="hexagon", size=1.5, rewards=["loot:explorer"])
    c.q("explorers_compass", "Explorer's Compass", "i:explorerscompass:explorerscompass",
        "Craft an Explorer's Compass. It points to any structure.")
    c.q("natures_compass", "Nature's Compass", "i:naturescompass:naturescompass",
        "Craft a Nature's Compass. It points to any biome.")
    c.branch(-2)
    c.q("lootr_1", "A Chest Just for You", "a:lootr:1chest",
        "Open a Lootr chest. Each player gets their own loot.", icon="minecraft:chest")
    c.q("lootr_10", "Ten Chests", "a:lootr:10loot", "Open ten Lootr containers.",
        deps="lootr_1", icon="minecraft:chest")
    c.q("lootr_25", "Twenty-Five Chests", "a:lootr:25loot", "Open twenty-five Lootr containers.", deps="lootr_10",
        icon="minecraft:chest", rewards=["loot:explorer"])
    c.q("lootr_100", "A Hundred Chests", "a:lootr:100loot", "Open a hundred Lootr containers.", deps="lootr_25",
        icon="minecraft:ender_chest", rewards=["loot:explorer"])
    c.branch(2)
    c.q("dungeon_zombie", "A Zombie Dungeon", "a:betterdungeons:zombie_dungeon", "Find a zombie dungeon.",
        icon="minecraft:zombie_head")
    c.q("dungeon_skeleton", "A Skeleton Dungeon", "a:betterdungeons:skeleton_dungeon", "Find a skeleton dungeon.",
        icon="minecraft:skeleton_skull")
    c.q("dungeon_spider", "A Spider Cave", "a:betterdungeons:spider_dungeon", "Find a spider dungeon.",
        icon="minecraft:cobweb")
    c.q("dungeon_all", "Every Dungeon", "a:betterdungeons:all_dungeons", "Find every kind of Better Dungeons dungeon.",
        deps=["dungeon_zombie", "dungeon_skeleton", "dungeon_spider"],
        icon="minecraft:mossy_cobblestone", rewards=["loot:explorer"])
    c.branch(3)
    c.q("tavern", "The Tavern", "a:nova_structures:adventure/find_tavern", "Find a tavern.", icon="minecraft:barrel")
    c.q("witch_villa", "The Witch's Villa", "a:nova_structures:adventure/find_witch_villa", "Find a witch villa.",
        icon="minecraft:cauldron")
    c.q("illager_manor", "The Illager Manor", "a:nova_structures:adventure/find_illager_manor",
        "Find an illager manor.", icon="minecraft:crossbow")
    c.q("lone_citadel", "The Lone Citadel", "a:nova_structures:adventure/find_lone_citadel",
        "Find a lone citadel.", icon="minecraft:stone_bricks")
    c.branch(-3)
    c.q("nether", "The Nether", "a:minecraft:story/enter_the_nether", "Enter the Nether.",
        icon="minecraft:obsidian")
    c.q("fortress", "A Fortress", "a:minecraft:nether/find_fortress", "Find a Nether fortress.", deps="nether",
        icon="minecraft:nether_bricks")
    c.q("bastion", "A Bastion", "a:minecraft:nether/find_bastion", "Find a bastion remnant.", deps="nether",
        icon="minecraft:gilded_blackstone")
    c.q("nether_keep", "The Nether Keep", "a:nova_structures:nether/find_keep", "Find a Nether keep.", deps="nether",
        icon="minecraft:blackstone")
    c.branch(-4)
    c.q("end", "The End", "a:minecraft:story/enter_the_end", "Enter the End.", deps="nether",
        icon="minecraft:end_stone")
    c.q("end_city", "An End City", "a:minecraft:end/find_end_city", "Find an End city.", deps="end",
        icon="minecraft:purpur_block")
    c.q("end_castle", "The End Castle", "a:nova_structures:end/find_end_castle", "Find an End castle.", deps="end",
        icon="minecraft:end_stone_bricks", rewards=["loot:explorer"])
    c.branch(4)
    c.q("atlas_tf", "The Twilight Forest", "d:twilightforest:twilight_forest", "Enter the Twilight Forest.",
        icon="minecraft:oak_sapling")
    c.q("magic_map", "A Magic Map", "a:twilightforest:magic_map", "Make a Twilight Forest magic map.", deps="atlas_tf",
        icon="minecraft:map")
    c.q("atlas_undergarden", "The Undergarden", "d:undergarden:undergarden", "Enter the Undergarden.",
        icon="minecraft:stone_bricks")
    c.q("adventuring_time", "Adventuring Time", "a:minecraft:adventure/adventuring_time",
        "Visit every overworld biome.", icon="minecraft:diamond_boots",
        shape="hexagon", rewards=["loot:explorer", "loot:explorer"])


def bestiary():
    c = Chapter("bestiary", "Bestiary", SIDE, "l2hostility:hostility_detector", "side",
                plain="Hostile mobs grow stronger. Learn their traits and hunt the monsters of the wild.")
    c.q("bestiary_start", "Know Your Enemy", "a:l2hostility:hostility/root",
        "Mobs gain levels and traits the further you go. Keep fighting until one drops a Hostility Orb as a "
        "reward.",
        icon="minecraft:zombie_head", shape="hexagon", size=1.5)
    c.q("detector", "Read the Signs", "a:l2hostility:hostility/detector", "Use a Hostility Detector.",
        icon="l2hostility:hostility_detector")
    c.q("glasses", "Detector Glasses", "i:l2hostility:detector_glasses",
        "Craft Detector Glasses to see mob traits.")
    c.q("kill_first", "First Trait", "a:l2hostility:hostility/kill_first",
        "Kill a mob with a trait.",
        icon="minecraft:iron_sword", rewards=["loot:hunter"])
    c.q("kill_5_traits", "Five Traits", "a:l2hostility:hostility/kill_5_traits",
        "Kill a mob with five traits.", deps="kill_first", icon="minecraft:diamond_sword")
    c.q("kill_10_traits", "Ten Traits", "a:l2hostility:hostility/kill_10_traits",
        "Kill a mob with ten traits.", deps="kill_5_traits", icon="minecraft:netherite_sword", rewards=["loot:hunter"])
    c.branch(-2)
    c.q("sanity", "A Bottle of Sanity", "i:l2hostility:bottle_of_sanity",
        "Brew a Bottle of Sanity. It lowers your own hostility level.", deps="bestiary_start")
    c.q("chaos_ingot", "Chaos Ingot", "a:l2hostility:hostility/ingot", "Make a chaos ingot.", deps="bestiary_start",
        icon="l2hostility:chaos_ingot")
    c.q("miracle", "A Miracle", "a:l2hostility:hostility/miracle", "Earn L2 Hostility's miracle advancement.",
        deps="chaos_ingot",
        icon="minecraft:totem_of_undying")
    c.branch(2)
    for slug, ent, title, plain, icon in [
        ("frostmaw", "mowziesmobs:frostmaw", "The Frostmaw", "Slay a Frostmaw in a snowy biome.",
         "minecraft:blue_ice"),
        ("wroughtnaut", "mowziesmobs:ferrous_wroughtnaut", "The Wroughtnaut",
         "Slay the Ferrous Wroughtnaut in its underground hall.", "minecraft:iron_axe"),
        ("umvuthi", "mowziesmobs:umvuthi", "Umvuthi", "Slay Umvuthi in a savanna.", "minecraft:gold_block"),
        ("sculptor", "mowziesmobs:sculptor", "The Sculptor", "Defeat the Sculptor on its peak.",
         "minecraft:chiseled_stone_bricks"),
    ]:
        c.q(slug, title, f"k:{ent}", plain, icon=icon, rewards=["loot:hunter"])
    c.branch(3)
    for slug, ent, title, plain, icon in [
        ("pumpkinhead", "born_in_chaos_v1:lord_pumpkinhead", "Lord Pumpkinhead", "Slay Lord Pumpkinhead.",
         "minecraft:carved_pumpkin"),
        ("bonescaller", "born_in_chaos_v1:supreme_bonescaller", "The Supreme Bonescaller",
         "Slay the Supreme Bonescaller.", "minecraft:bone_block"),
        ("krampus", "born_in_chaos_v1:krampus", "Krampus", "Slay Krampus.", "minecraft:chain"),
    ]:
        c.q(slug, title, f"k:{ent}", plain, icon=icon, rewards=["loot:hunter"])


def hearth():
    c = Chapter("hearth", "Hearth", SIDE, "farmersdelight:cooking_pot", "side",
                plain="Farmer's Delight: good food keeps a mage on their feet.")
    c.q("hearth_start", "The Kitchen", "i:farmersdelight:cooking_pot", "Craft a cooking pot.",
        shape="hexagon", size=1.5)
    c.q("skillet", "The Skillet", "i:farmersdelight:skillet", "Craft a skillet.")
    c.q("stove", "The Stove", "i:farmersdelight:stove", "Craft a stove.")
    c.q("cabinet", "Kitchen Cabinet", "i:farmersdelight:oak_cabinet", "Craft an oak cabinet.")
    c.branch(-2)
    c.q("rice", "Rice", "i:farmersdelight:rice*8", "Grow eight rice. Plant it in shallow water.")
    c.q("tomato", "Tomatoes", "i:farmersdelight:tomato*8", "Grow eight tomatoes.")
    c.q("cabbage", "Cabbage", "i:farmersdelight:cabbage*8", "Grow eight cabbages.")
    c.q("onion", "Onions", "i:farmersdelight:onion*8", "Grow eight onions.")
    c.branch(2)
    meals = [
        ("beef_stew", "Beef Stew"), ("chicken_soup", "Chicken Soup"), ("fried_rice", "Fried Rice"),
        ("pasta_with_meatballs", "Pasta and Meatballs"), ("fish_stew", "Fish Stew"),
        ("ratatouille", "Ratatouille"), ("stuffed_pumpkin_block", "A Stuffed Pumpkin"),
        ("shepherds_pie_block", "Shepherd's Pie"),
    ]
    for i, (iid, title) in enumerate(meals):
        c.q(f"meal_{iid}", title, f"i:farmersdelight:{iid}", f"Cook {title.lower().removeprefix('a ')}.",
            deps=[] if iid == "shepherds_pie_block" else ["hearth_start"],
            rewards=["loot:hearth"] if i % 3 == 2 else [])
    c.branch(0)
    c.q("feast", "A Feast", "i:farmersdelight:roast_chicken_block", "Cook a roast chicken feast for your team.",
        shape="hexagon", size=1.5,
        rewards=["team:loot:hearth"])


def thaumaturgy():
    c = Chapter("thaumaturgy", "Thaumaturgy", MAIN, "thaumaturge:thaumonomicon", "side",
                plain="Optional, and open from the start. Study the world, distil its essence, and mind the warp.")
    c.q("thaum_start", "Vis Crystals", "i:thaumaturge:essentia_crystal*3",
        "Mine three different vis crystals. They only grow in land nobody had explored before this mod: go past "
        "the edge of your map and look in caves.", shape="hexagon", size=1.5)
    c.q("thaum_dream", "Sleep on It", "c",
        "With a crystal picked up, sleep in a bed. You wake with a strange book: read it, then tick this.",
        deps="thaum_start",
        icon="minecraft:red_bed")
    c.q("thaum_salis", "Salis Mundus", "i:thaumaturge:salis_mundus",
        "Craft flint, a bowl, redstone and three different vis crystals together.", deps="thaum_start")
    c.q("thaum_book", "The Thaumonomicon", "i:thaumaturge:thaumonomicon",
        "Use Salis Mundus on a bookshelf. Each entry's first page lists what it needs.",
        deps="thaum_salis", rewards=["loot:explorer"])
    c.q("thaum_workbench", "Arcane Workbench", "i:thaumaturge:arcane_workbench",
        "Use Salis Mundus on a crafting table, then break it and pick it up once.", deps="thaum_salis")
    c.q("thaum_lens", "The Thaumometer", "i:thaumaturge:thaumometer",
        "Craft it in the Arcane Workbench. Hold use while looking at blocks, items and creatures to study them.",
        deps="thaum_workbench")
    c.q("thaum_table", "Research Table", ["i:thaumaturge:table_wood*2", "i:thaumaturge:scribing_tools"],
        "Make two Wood Tables and Scribing Tools. Place the tables side by side and use the tools on them.")
    c.q("thaum_theory", "A First Theory", "c",
        "Click a theory in the Thaumonomicon, holding paper and inked tools. Link its aspects on the research "
        "table, then use the finished note.",
        deps=["thaum_table", "thaum_book"], icon="minecraft:paper", rewards=["loot:explorer"])

    c.branch(-2)
    c.q("thaum_crucible", "The Crucible", "i:thaumaturge:crucible",
        "Research Alchemy, use Salis Mundus on a cauldron, then break it and pick it up once. It needs water and "
        "heat below.", deps="thaum_book")
    c.q("thaum_nitor", "Nitor", "i:thaumaturge:nitor_yellow",
        "Melt items for lux, ignis and potentia in the crucible, then throw in glowstone dust.", deps="thaum_crucible")
    c.q("thaum_alumentum", "Alumentum", "i:thaumaturge:alumentum",
        "Research it, then throw coal into a crucible of ignis, potentia and perditio.", deps="thaum_nitor")
    c.q("thaum_metals", "Brass and Thaumium", ["i:thaumaturge:ingot_brass", "i:thaumaturge:ingot_thaumium"],
        "Research Metallurgy. Copper makes brass; iron makes thaumium, once you have an alchemy theory.",
        deps=["thaum_nitor", "thaum_theory"])
    c.q("thaum_smelter", "Essentia Smeltery", ["i:thaumaturge:smelter_basic", "i:thaumaturge:alembic"],
        "Craft a smeltery and an alembic, and stack the alembic on top. Smelting gives off flux, so keep it modest.",
        deps=["thaum_alumentum", "thaum_metals"])
    c.q("thaum_jars", "Warded Jars", "i:thaumaturge:jar_normal*4",
        "Craft four jars. Move essentia by hand with a phial.", deps="thaum_smelter")
    c.q("thaum_tubes", "Essentia Tubes", "i:thaumaturge:tube*8",
        "Research and craft eight tubes to carry essentia from alembic to jar.",
        deps="thaum_jars", rewards=["loot:explorer"])

    c.branch(2)
    c.q("thaum_wand", "Your First Wand", "i:thaumaturge:wand",
        "Open the Auromancy entry, then go below Y -54 and above Y 128. Craft a wand and hold use to draw vis from "
        "the air or a node.", deps="thaum_nitor")
    c.q("thaum_focus", "A Blank Focus", "i:thaumaturge:focus_1", "Make a Blank Lesser Focus in the crucible.",
        deps="thaum_wand")
    c.q("thaum_manipulator", "Focal Manipulator", "i:thaumaturge:focal_manipulator",
        "The research asks you to be set on fire: keep water close. Then craft it and design a spell for your focus.",
        deps="thaum_focus",
        rewards=["loot:hunter"])

    c.branch(0)
    c.q("thaum_matrix", "The Infusion Altar", ["i:thaumaturge:infusion_matrix", "i:thaumaturge:pedestal_arcane*3"],
        "Craft these, build the altar the Infusion entry shows, and use Salis Mundus on the matrix.",
        deps=["thaum_smelter", "thaum_theory"])
    c.q("thaum_ring", "Cloudstepper Ring", "i:thaumaturge:cloud_ring",
        "Ring in the centre, crystal and feather around it, aer in jars nearby. Use a wand on the matrix to start.",
        deps=["thaum_matrix", "thaum_jars", "thaum_wand"],
        shape="hexagon", size=1.5, rewards=["loot:explorer"])

    c.branch(-4)
    c.q("thaum_golem", "A Golem of Your Own", "c",
        "Research the Golem Press and build it. Feed it machina essentia, make a golem, then tick this.",
        deps=["thaum_tubes", "thaum_wand"], icon="thaumaturge:mind_clockwork", optional=True)
    c.q("thaum_seal", "Control Seals", ["i:thaumaturge:seal_pickup", "i:thaumaturge:golem_bell"],
        "Craft a Collect seal and a Golemancer's Bell. Place the seal and your golem fetches what drops there.",
        deps="thaum_golem",
        optional=True, rewards=["loot:hearth"])

    c.branch(4)
    c.q("thaum_cult", "The Crimson Cult", "k:thaumaturge:cultist_cleric*3",
        "Study a cultist with your thaumometer, then slay three Crimson Clerics. Look for red portals and "
        "obelisks in newly explored land.",
        deps="thaum_lens", icon="minecraft:red_banner", rewards=["loot:hunter"])
    c.q("thaum_rites", "Crimson Rites", "i:thaumaturge:curio_rites",
        "Cultists rarely drop this book; Looting helps. What it teaches brings warp. Some fades, some never does: "
        "a Sanity Checker shows how much you carry.", deps="thaum_cult", rewards=["loot:hunter"])

    c.branch(0)
    c.q("thaum_void", "A Seed from Outside", "i:thaumaturge:void_seed",
        "Go far from every base: flux and taint ruin builds. Study a flux rift with your thaumometer, infuse a "
        "Causality Collapser, throw it at the rift and run. Void Seeds fall out.", deps=["thaum_matrix", "thaum_rites"])
    c.q("thaum_eye", "Eldritch Eyes", "i:thaumaturge:eldritch_eye*4",
        "Study a Void Seed with your thaumometer, then infuse four Eyes. Their research stays hidden until your "
        "warp passes 50, and warp has nasty side effects.", deps="thaum_void",
        rewards=["loot:hunter"])
    c.q("thaum_outer", "The Outer Lands", "d:thaumaturge:outer_lands",
        "Find an Eldritch Obelisk with an aura node above its altar and 100 vis in the air. Seat four Eyes, fight "
        "the guardians, pour in wand vis and step through.", deps="thaum_eye", icon="minecraft:ender_eye")
    c.q("thaum_pearl", "Primordial Pearl", "i:thaumaturge:primordial_pearl",
        "Defeat the boss of the Outer Lands maze and open the reliquary it guards.", deps="thaum_outer",
        shape="hexagon", size=2.0, rewards=["loot:hunter", "loot:explorer"])


def define():
    tables()
    prologue()
    act1()
    thaumaturgy()  # listed next to Act I; its act stays "side", so rewards do not change
    arcane()
    occult()
    natural()
    act3()
    finale()
    builders_guild()
    building_school()
    workshop()
    atlas()
    bestiary()
    hearth()


def main(argv):
    define()
    if argv[1:] == ["--dump-outline"]:
        dump_outline()
        return 0
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    build(argv[1])
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
