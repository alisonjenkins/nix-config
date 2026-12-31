# 0082. Adopt the hire-your-mck skill for consulting-style decks

- Status: Accepted
- Date: 2026-12-31

## Context

The `pptx` skill builds and edits PowerPoint files. Neither it nor any skill in
`home/skills` covers what makes a strategy or board deck work: a storyline,
slide titles that state the conclusion, and a source for every number.

[hire-your-mck](https://github.com/brianlee0113/hire-your-mck) does. The model
writes one JSON spec, a checker rejects a weak or unsourced one, and a renderer
turns it into a `.pptx` with native charts plus an `.xlsx` that lists each
number's source.

## Decision

Ship version 1.5.0 as a third-party skill, built by
`home/programs/claude-code/hire-your-mck.nix`.

- **Adopt, do not rewrite.** The renderer is 292 KB of Python and the checker
  101 KB. The licence is MIT, and its notice ships with the skill.
- **Pin the commit, not the tag.** A tag can move, and these scripts run on our
  machines. An update is a reviewed change to `rev` and `hash`.
- **Python comes from Nix.** Upstream tells the model to run `python` and to
  `pip install` what is missing. Each script gets a shebang to a Python that has
  every dependency, and the text now says to run the scripts directly. The
  build fails if a replacement finds nothing, or if a pip instruction remains.
- **Fonts come from Nix.** The renderer measures text with font files from
  fixed paths that NixOS lacks. Without them it guesses widths, silently.
- **`name-only`, routed from `documents`.** The family carries the trigger
  words, so the full description stays out of every session's listing.
- **Leave it out of the cloud kit.** It would grow the kit from 335 MiB to
  702 MiB, and every new cloud environment downloads the kit during setup.
  `documents` does ship there, so its routing falls back to `pptx` where this
  skill is missing. It is not linked into `~/.agents/skills` either, which
  holds only `home/skills`.

## Alternatives rejected

- **Upstream's Claude plugin installer.** It updates outside `flake.lock`, and
  plugin skills ignore `skillOverrides`.
- **Our own storyline guidance on top of `pptx`.** It would have no checker and
  no source workbook, which are the parts worth having.
- **nixpkgs' `pymupdf` as it is.** It brings 1 GiB of OCR data for every
  language, which this skill never uses. Limiting tesseract to English removes
  it, at the cost of building MuPDF and PyMuPDF ourselves.

## Consequences

- MuPDF and PyMuPDF are not in cache.nixos.org in this form. They rebuild when
  nixpkgs changes them. `pypdf` is the fallback `verify.py` already supports,
  if that becomes a burden.
- The project is young (created 2026-11-06) and has one contributor. If it
  stops, the pinned copy keeps working and we own any fix.
- No upstream tests were found. `skills-hire-your-mck` covers our packaging
  and one example deck, not the quality of the advice.
- The instructions and references are about 19,500 words. `SKILL.md` alone is
  about 3,700; the rest loads when it points there.
- The skill's closure is 449 MiB on each machine that installs it.
- Cloud sessions build decks with `pptx`, without the storyline and sourcing
  checks.
- `verify.py` fetches the URLs named in a spec. The other scripts use no
  network.

## Evidence

- `nix build .#checks.x86_64-linux.skills-hire-your-mck` runs the packaged
  scripts offline, with no Python on `PATH`, and opens both output files. PR CI
  runs it when the package or its test changes.

## Revisit when

- Upstream releases a version worth taking, or goes quiet with a bug we hit.
- Decks made in cloud sessions need the checks enough to justify the size.
- `pptx` or another maintained skill gains storyline and sourcing checks.
