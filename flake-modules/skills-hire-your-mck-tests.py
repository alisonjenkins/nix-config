"""Assertions on the packaged hire-your-mck skill. Usage: <skill dir> <spec.json> <render output dir>"""
import json
import pathlib
import subprocess
import sys

import openpyxl
import pptx
import pymupdf

skill, spec_path, out = map(pathlib.Path, sys.argv[1:])
sys.path.insert(0, str(skill / "scripts"))
import verify  # noqa: E402
from renderer import measure  # noqa: E402

spec = json.loads(spec_path.read_text(encoding="utf-8"))

deck = out / f"{spec_path.stem}.pptx"
assert deck.stat().st_size > 0, f"{deck} is empty"
slides = len(pptx.Presentation(str(deck)).slides)
assert slides == len(spec["slides"]) > 0, f"{slides} slides rendered, spec has {len(spec['slides'])}"

book = out / f"{spec_path.stem}-sources.xlsx"
assert book.stat().st_size > 0, f"{book} is empty"
assert openpyxl.load_workbook(book).sheetnames, f"{book} has no sheets"

# Without its font files the renderer silently falls back to guessed widths.
for family in measure._FILES:
    for bold in (False, True):
        assert measure._font(family, bold), f"no font file for {family} (bold={bold})"

# Without pymupdf, verify.py reports every PDF source as unreachable.
pdf = pymupdf.open()
pdf.new_page().insert_text((72, 72), "revenue grew 18% a year")
assert "18%" in verify.page_text(pdf.tobytes(), "application/pdf", "https://example.com/a.pdf")

# check.py must reject a number whose data point is gone.
spec["data_points"] = []
broken = pathlib.Path("broken.json")
broken.write_text(json.dumps(spec), encoding="utf-8")
result = subprocess.run([skill / "scripts/check.py", broken], capture_output=True, text=True)
assert result.returncode == 1, f"check.py accepted a spec without data points: {result.stdout}"
assert "Traceback" not in result.stderr, result.stderr

print(f"ok: {slides} slides")
