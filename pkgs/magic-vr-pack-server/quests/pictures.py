#!/usr/bin/env python3
"""Draw the Building School pictures as PNGs, using only the standard library.

Usage:
  pictures.py OUT_DIR     write <name>.png for every picture into OUT_DIR

Each picture is one or two panels of text, one character per block. The
optional second grid in a panel gives each block's depth: a higher number
stands further towards the viewer and casts a shadow to its right and below.
The client zip ships the PNGs in kubejs/assets/, which KubeJS loads as a
resource pack. gen.py reads PICTURES to check names and sizes.
"""
import struct
import sys
import zlib
from pathlib import Path

T = 16          # pixels per block
GAP = 24        # pixels between two panels
SKY = (168, 204, 230)

COLOURS = {
    "plank": (178, 142, 88), "log": (92, 68, 42), "stone": (128, 128, 130),
    "cobble": (108, 108, 112), "white": (222, 216, 204), "roof": (84, 52, 44),
    "trim": (62, 44, 32), "glass": (150, 205, 222), "door": (122, 82, 46),
    "grass": (104, 154, 72), "dirt": (126, 92, 62), "path": (166, 138, 88),
    "leaf": (66, 116, 52), "lamp": (255, 206, 108), "water": (70, 118, 200),
    "purple": (128, 86, 178), "blue": (72, 84, 140), "wool": (232, 232, 232),
    "red": (178, 58, 52), "floor": (150, 114, 70), "dark": (52, 48, 58),
}


def shade(c, f):
    return tuple(max(0, min(255, int(v * f))) for v in c)


class Canvas:
    def __init__(self, w, h, bg=SKY):
        self.w, self.h = w, h
        self.rows = [bytearray(bytes(bg) * w) for _ in range(h)]

    def rect(self, x, y, w, h, c):
        x2, y2 = min(self.w, x + w), min(self.h, y + h)
        x, y = max(0, x), max(0, y)
        if x2 > x:
            for row in self.rows[y:y2]:
                row[x * 3:x2 * 3] = bytes(c) * (x2 - x)

    def darken(self, x, y, w, h, f):
        for row in self.rows[y:y + h]:
            for i in range(x * 3, min(self.w, x + w) * 3):
                row[i] = int(row[i] * f)

    def png(self):
        def chunk(kind, data):
            body = kind + data
            return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body))
        raw = b"".join(b"\0" + bytes(r) for r in self.rows)
        return (b"\x89PNG\r\n\x1a\n"
                + chunk(b"IHDR", struct.pack(">IIBBBBB", self.w, self.h, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw, 9)) + chunk(b"IEND", b""))


# --------------------------------------------------------------- blocks ----


def planks(name):
    def draw(c, x, y):
        col = COLOURS[name]
        c.rect(x, y, T, T, col)
        for i in range(0, T, 4):
            c.rect(x, y + i + 3, T, 1, shade(col, 0.82))
        c.rect(x + 5, y, 1, 3, shade(col, 0.82))
        c.rect(x + 11, y + 8, 1, 3, shade(col, 0.82))
    return draw


def bricks(name, f=1.0):
    def draw(c, x, y):
        col = shade(COLOURS[name], f)
        c.rect(x, y, T, T, col)
        line = shade(col, 0.78)
        c.rect(x, y + 7, T, 1, line)
        c.rect(x, y + 15, T, 1, line)
        c.rect(x + 7, y, 1, 7, line)
        c.rect(x + 15, y + 8, 1, 7, line)
    return draw


def rough(name, f=1.0):
    def draw(c, x, y):
        col = shade(COLOURS[name], f)
        c.rect(x, y, T, T, col)
        for px, py, w, h, g in ((1, 1, 5, 4, 1.15), (8, 2, 6, 5, 0.85), (2, 8, 6, 5, 0.88),
                                (10, 9, 5, 5, 1.12)):
            c.rect(x + px, y + py, w, h, shade(col, g))
    return draw


def flat(name, f=1.0):
    def draw(c, x, y):
        col = shade(COLOURS[name], f)
        c.rect(x, y, T, T, col)
        c.rect(x, y + T - 1, T, 1, shade(col, 0.93))
        c.rect(x + T - 1, y, 1, T, shade(col, 0.93))
    return draw


def post(name):
    def draw(c, x, y):
        col = COLOURS[name]
        c.rect(x, y, T, T, col)
        for i in (2, 6, 11):
            c.rect(x + i, y, 1, T, shade(col, 0.75))
    return draw


def beam(name):
    def draw(c, x, y):
        col = COLOURS[name]
        c.rect(x, y, T, T, col)
        for i in (2, 6, 11):
            c.rect(x, y + i, T, 1, shade(col, 0.75))
    return draw


def window(c, x, y):
    c.rect(x, y, T, T, COLOURS["trim"])
    c.rect(x + 2, y + 2, 12, 12, COLOURS["glass"])
    c.rect(x + 7, y + 2, 1, 12, COLOURS["trim"])
    c.rect(x + 3, y + 3, 3, 3, (226, 244, 250))


def shutter(c, x, y):
    c.rect(x, y, T, T, COLOURS["blue"])
    for i in range(2, 14, 3):
        c.rect(x + 2, y + i, 12, 1, shade(COLOURS["blue"], 0.7))


def door(top):
    def draw(c, x, y):
        col = COLOURS["door"]
        c.rect(x, y, T, T, col)
        c.rect(x, y, 1, T, shade(col, 0.6))
        c.rect(x + 15, y, 1, T, shade(col, 0.6))
        if top:
            c.rect(x + 3, y + 4, 10, 6, COLOURS["glass"])
        else:
            c.rect(x + 3, y + 3, 10, 9, shade(col, 0.82))
            c.rect(x + 12, y, 2, 2, COLOURS["lamp"])
    return draw


def stair(name, left, top):
    """A stair seen from the side. left/top say which corner is cut away."""
    def draw(c, x, y):
        col = COLOURS[name]
        c.rect(x, y + (8 if top else 0), T, 8, col)
        c.rect(x + (8 if left else 0), y + (0 if top else 8), 8, 8, col)
        if top:
            c.rect(x + (8 if left else 0), y, 8, 1, shade(col, 1.35))
            c.rect(x + (0 if left else 8), y + 8, 8, 1, shade(col, 1.35))
    return draw


def slab(name, top):
    def draw(c, x, y):
        c.rect(x, y + (0 if top else 8), T, 8, COLOURS[name])
        c.rect(x, y + (0 if top else 8), T, 1, shade(COLOURS[name], 1.3))
    return draw


def lantern(c, x, y):
    c.rect(x + 7, y, 2, 5, COLOURS["dark"])
    c.rect(x + 4, y + 5, 8, 9, COLOURS["dark"])
    c.rect(x + 5, y + 6, 6, 7, COLOURS["lamp"])


def torch(c, x, y):
    c.rect(x + 7, y + 6, 2, 8, COLOURS["log"])
    c.rect(x + 6, y + 3, 4, 4, COLOURS["lamp"])


def flowers(c, x, y):
    c.rect(x + 1, y + 9, 14, 7, COLOURS["leaf"])
    for px, py, col in ((2, 6, "red"), (7, 4, "lamp"), (12, 7, "red")):
        c.rect(x + px, y + py, 3, 3, COLOURS[col])


def bush(c, x, y):
    c.rect(x + 1, y + 3, 14, 13, COLOURS["leaf"])
    for px, py in ((3, 5), (9, 7), (5, 11), (11, 12)):
        c.rect(x + px, y + py, 2, 2, shade(COLOURS["leaf"], 1.3))


def fence(c, x, y):
    col = COLOURS["log"]
    c.rect(x + 6, y, 4, T, col)
    c.rect(x, y + 3, T, 2, col)
    c.rect(x, y + 9, T, 2, col)


def grass(c, x, y):
    c.rect(x, y, T, T, COLOURS["dirt"])
    c.rect(x, y, T, 5, COLOURS["grass"])


def crystal(c, x, y):
    col = COLOURS["purple"]
    c.rect(x + 6, y, 4, T, shade(col, 1.4))
    c.rect(x + 3, y + 5, 3, 11, col)
    c.rect(x + 10, y + 7, 3, 9, shade(col, 1.15))


def bed(c, x, y):
    c.rect(x, y, T, T, COLOURS["red"])
    c.rect(x + 2, y + 2, 12, 5, COLOURS["wool"])


def books(c, x, y):
    c.rect(x, y, T, T, COLOURS["door"])
    for sy in (2, 9):
        for i, col in enumerate(("red", "blue", "leaf", "lamp", "purple", "red")):
            c.rect(x + 2 + i * 2, y + sy, 2, 5, COLOURS[col])


def over(back, front):
    """Something small in front of a full block."""
    def draw(c, x, y):
        back(c, x, y)
        front(c, x, y)
    return draw


BLOCKS = {
    " ": None,
    ".": None,                          # sky, or empty floor in a plan
    "p": planks("plank"), "f": planks("floor"), "W": flat("white"), "w": flat("wool"),
    "S": bricks("stone"), "s": bricks("stone", 0.82), "t": bricks("stone", 1.14),
    "C": rough("cobble"), "c": rough("cobble", 0.8),
    "L": post("log"), "B": beam("log"), "D": flat("dark"),
    "O": window, "H": shutter, "d": door(False), "a": door(True),
    "R": planks("roof"), "/": stair("roof", True, True), "\\": stair("roof", False, True),
    "<": stair("trim", True, True), ">": stair("trim", False, True), "X": planks("trim"),
    "(": stair("stone", False, False), ")": stair("stone", True, False),
    "_": slab("stone", False), "-": slab("trim", True), "=": slab("trim", False),
    "l": lantern, "i": torch, "F": flowers, "b": bush, "n": fence,
    "G": grass, "g": flat("grass"), "P": rough("path"), "~": flat("water"),
    "A": crystal, "V": planks("purple"), "{": stair("purple", True, True),
    "}": stair("purple", False, True), "q": flat("blue"), "r": flat("red"),
    "e": bed, "k": books, "y": flat("lamp"),
    # Decorations with a wall, a lawn or a floor behind them.
    "1": over(flat("white"), torch), "2": over(flat("white"), lantern),
    "3": over(flat("white"), flowers), "4": over(flat("grass"), flowers),
    "5": over(flat("grass"), bush), "6": over(planks("floor"), flowers),
}


def panel(c, ox, oy, rows, depth):
    def d(x, y):
        if depth is None or not (0 <= y < len(depth) and 0 <= x < len(depth[y])):
            return 0
        return int(depth[y][x]) if depth[y][x].isdigit() else 0

    for y, row in enumerate(rows):
        for x, ch in enumerate(row):
            if BLOCKS[ch]:
                BLOCKS[ch](c, ox + x * T, oy + y * T)
    if depth is None:
        return
    for y, row in enumerate(rows):
        for x, ch in enumerate(row):
            if ch in " .Gbin":
                continue
            up, left = d(x, y - 1) - d(x, y), d(x - 1, y) - d(x, y)
            if up > 0:
                c.darken(ox + x * T, oy + y * T, T, min(T, 4 * up), 0.55)
            if left > 0:
                c.darken(ox + x * T, oy + y * T, min(T, 3 * left), T, 0.62)


# ------------------------------------------------------------- pictures ----

BOX = [
    ".............",
    ".............",
    ".............",
    ".............",
    ".............",
    "..ppppppppp..",
    "..ppppppppp..",
    "..pOppapOpp..",
    "..ppppdpppp..",
    "GGGGGGGGGGGGG",
]

PICTURES = {
    "box": [(BOX, None)],
    "shape": [
        ([".............", ".............", "..fffffffff..", "..fffffffff..", "..fffffffff..",
          "..fffffffff..", "..fffffffff..", ".............", "............."], None),
        ([".............", "..fffffffff..", "..fffffffff..", "..fffffffff..", "..fffffffff..",
          "..fffffffff..", ".......fffff.", ".......fffff.", ".......fffff."], None),
    ],
    "palette": [
        ([
            "pCrqpS",
            "SpWCVp",
            "qVpSrC",
            "CrSpqW",
            "pWCVSp",
            "GGGGGG",
        ], None),
        ([
            "BBBBBB",
            "LWWWWL",
            "LHOOHL",
            "LWWWWL",
            "LWWWWL",
            "SSSSSS",
        ], None),
    ],
    "frame": [
        (["...........", ".WWWWWWWWW.", ".WWWWWWWWW.", ".WWOWaWOWW.", ".WWWWdWWWW.", "GGGGGGGGGGG"], None),
        (["...........", ".BBBBBBBBB.", ".LWWLWLWWL.", ".LOWLaLWOL.", ".LWWLdLWWL.", "GGGGGGGGGGG"], None),
    ],
    "depth": [
        ([
            "..........",
            ".BBBBBBBB.",
            ".LWWWWWWL.",
            ".LWWOOWWL.",
            ".LWWWWWWL.",
            ".SSSSSSSS.",
            "GGGGGGGGGG",
        ], None),
        ([
            "..........",
            ".BBBBBBBB.",
            ".LWWWWWWL.",
            ".LWHOOHWL.",
            ".LWW33WWL.",
            ".SSSSSSSS.",
            "GGGGGGGGGG",
        ], [
            "0000000000",
            "0333333330",
            "0311111130",
            "0312002130",
            "0311331130",
            "0333333330",
            "0000000000",
        ]),
    ],
    "base": [
        ([".........", ".BBBBBBB.", ".LWWWWWL.", ".LWWOWWL.", ".LWWWWWL.", ".LWWWWWL.", "GGGGGGGGG"], None),
        ([".........", ".BBBBBBB.", ".LWWWWWL.", ".LWWOWWL.", ".LWWWWWL.", "CSCCSCCSC", "GGGGGGGGG"],
         ["000000000", "033333330", "031111130", "031101130", "031111130", "444444444", "000000000"]),
    ],
    "roof": [
        ([
            ".............",
            ".............",
            ".............",
            ".............",
            ".............",
            "..XXXXXXXXX..",
            "..BBBBBBBBB..",
            "..LWWLWLWWL..",
            "..LOWLaLWOL..",
            "..LWWLdLWWL..",
            "GGGGGGGGGGGGG",
        ], None),
        ([
            "......=......",
            ".....<X>.....",
            "....<XWX>....",
            "...<XWWWX>...",
            "..<XWWOWWX>..",
            ".<XWWWWWWWX>.",
            "<XBBBBBBBBBX>",
            "..LWWLWLWWL..",
            "..LOWLaLWOL..",
            "..LWWLdLWWL..",
            "GGGGGGGGGGGGG",
        ], [
            "0000000000000",
            "0000044400000",
            "0000441440000",
            "0004411144000",
            "0044110114400",
            "0441111111440",
            "4433333333344",
            "0031131311300",
            "0030131310300",
            "0031131311300",
            "0000000000000",
        ]),
    ],
    "final": [
        (BOX, None),
        ([
            "......=......",
            ".....<X>.....",
            "....<XWX>S...",
            "...<XWWWXS...",
            "..<XWWOWWX>..",
            ".<XWWWWWWWX>.",
            "<XBBBBBBBBBX>",
            "..LW2LWL2WL..",
            "..LHOLaLOHL..",
            ".bCSSLdLSSCb.",
            "GGGGGGGGGGGGG",
        ], [
            "0000000000000",
            "0000044400000",
            "0000441440000",
            "0004411144000",
            "0044110114400",
            "0441111111440",
            "4433333333344",
            "0031131311300",
            "0032031302300",
            "0044431344400",
            "0000000000000",
        ]),
    ],
    "windows": [
        ([
            "...........",
            ".BBBBBBBBB.",
            ".LWOWWWWWL.",
            ".LWWWWOWWL.",
            ".LOWWWWWOL.",
            ".SSSSSSSSS.",
            "GGGGGGGGGGG",
        ], None),
        ([
            "...........",
            ".BBBBBBBBB.",
            ".LWWWWWWWL.",
            ".LHOHWHOHL.",
            ".LW3WWW3WL.",
            ".SSSSSSSSS.",
            "GGGGGGGGGGG",
        ], [
            "00000000000",
            "03333333330",
            "03111111130",
            "03202120230",
            "03131113130",
            "03333333330",
            "00000000000",
        ]),
    ],
    "texture": [
        (["SCSCSCSC", "CSCSCSCS", "SCSCSCSC", "CSCSCSCS", "SCSCSCSC", "CSCSCSCS"], None),
        (["tttStttt", "ttSStttS", "SSSSSCSS", "SCCSSSSs", "sCsssCCs", "ccCscccC"], None),
    ],
    "light": [
        ([
            "...........",
            ".BBBBBBBBB.",
            ".LW1WWW1WL.",
            ".LWWWaWWWL.",
            "iLW1WdW1WLi",
            "GGGGGGGGGGG",
        ], None),
        ([
            "...........",
            ".BBBBBBBBB.",
            ".LWW2W2WWL.",
            ".LWOWaWOWL.",
            "bLWWWdWWWLb",
            "GGGGGGGGGGG",
        ], [
            "00000000000",
            "03333333330",
            "03111111130",
            "03101110130",
            "03111111130",
            "00000000000",
        ]),
    ],
    "ground": [
        ([
            "ggggggggggg",
            "ggggggggggg",
            "ggfffffffgg",
            "ggfffffffgg",
            "ggfffffffgg",
            "ggggggggggg",
            "ggggggggggg",
            "ggggggggggg",
            "ggggggggggg",
        ], None),
        ([
            "g5ggggggg55",
            "5ggggggggg5",
            "ggfffffffgg",
            "g5fffffff5g",
            "g5fffffff5g",
            "g44gPPg44gg",
            "ggggPPPgggg",
            "5ggggPPPgg5",
            "55gggggPPgg",
        ], None),
    ],
    "circle": [
        ([
            "...........",
            "...SSSSS...",
            "..S.....S..",
            ".S.......S.",
            ".S.......S.",
            ".S.......S.",
            ".S.......S.",
            ".S.......S.",
            "..S.....S..",
            "...SSSSS...",
            "...........",
        ], None),
        ([
            ".....A.....",
            "....{V}....",
            "...{VVV}...",
            "..{VVVVV}..",
            ".{VVVVVVV}.",
            "..SSSSSSS..",
            "..SSSOSSS..",
            "..SSSSSSS..",
            "..SSSaSSS..",
            "..SSSdSSS..",
            "GGGGGGGGGGG",
        ], None),
    ],
    "arch": [
        ([
            ".........",
            ".SSSSSSS.",
            ".S.....S.",
            ".S.....S.",
            ".S.....S.",
            ".S.....S.",
            "GGGGGGGGG",
        ], None),
        ([
            ".........",
            ".SSStSSS.",
            ".SS...SS.",
            ".S(...)S.",
            ".S.....S.",
            ".S.....S.",
            "GGGGGGGGG",
        ], None),
    ],
    "village": [
        ([
            "................",
            "................",
            "................",
            "./\\../\\../\\../\\.",
            "/RR\\/RR\\/RR\\/RR\\",
            ".WW..WW..WW..WW.",
            ".WW..WW..WW..WW.",
            "GGGGGGGGGGGGGGGG",
        ], None),
        ([
            ".......=........",
            "....../R\\.......",
            "...../RRR\\......",
            "......SOS.......",
            "./\\...SSS../RRR\\",
            "/RR\\..SOS..LWOWL",
            ".WW.b.SSS.bLWWWL",
            ".WWbb.SOS.bLWWWL",
            "GGGGGGGGGGGGGGGG",
        ], None),
    ],
    "magic": [
        ([
            "...........",
            "...........",
            "...........",
            "...........",
            "...........",
            "....{V}....",
            "...{VVV}...",
            "...SSSSS...",
            "...SOSOS...",
            "...SSaSS...",
            "...SSdSS...",
            "GGGGGGGGGGG",
        ], None),
        ([
            ".....A.....",
            "....{V}....",
            "....VVV....",
            "...{VVV}...",
            "...VVVVV...",
            "...SSOSS...",
            "...tSSSt...",
            "....SOS..A.",
            "....SSS.DDD",
            ".l..SaS..D.",
            ".n.sSdSs...",
            "GGGGGGGGGGG",
        ], None),
    ],
    "room": [
        ([
            "LLLLLLLLL",
            "LeffffffL",
            "LfffffffL",
            "LfffffffL",
            "LfffffffL",
            "LfffffffL",
            "LLLLaLLLL",
        ], None),
        ([
            "LLLLOLLLL",
            "Lekf6fkkL",
            "LefffffkL",
            "LfqqqqqfL",
            "OfqppqqfO",
            "LyqqqqqyL",
            "LLLLaLLLL",
        ], None),
    ],
}


def size(name):
    panels = PICTURES[name]
    w = sum(len(rows[0]) for rows, _ in panels) * T + GAP * (len(panels) - 1)
    return w, max(len(rows) for rows, _ in panels) * T


def check():
    for name, panels in PICTURES.items():
        for rows, depth in panels:
            for grid in (rows, depth):
                if grid and {len(r) for r in grid} != {len(rows[0])}:
                    raise ValueError(f"picture {name}: uneven rows {[len(r) for r in grid]}")
            if depth and len(depth) != len(rows):
                raise ValueError(f"picture {name}: depth grid has {len(depth)} rows, blocks {len(rows)}")


def render(name):
    w, h = size(name)
    c = Canvas(w, h, (32, 28, 38))
    x = 0
    for rows, depth in PICTURES[name]:
        pw, ph = len(rows[0]) * T, len(rows) * T
        c.rect(x, 0, pw, h, SKY)
        panel(c, x, h - ph, rows, depth)
        x += pw + GAP
    return c.png()


def main(argv):
    if len(argv) != 2:
        print(__doc__, file=sys.stderr)
        return 2
    check()
    out = Path(argv[1])
    out.mkdir(parents=True, exist_ok=True)
    for name in PICTURES:
        (out / f"{name}.png").write_bytes(render(name))
    print(f"[pictures] {len(PICTURES)} pictures -> {out}")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
