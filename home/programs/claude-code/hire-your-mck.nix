# The third-party hire-your-mck skill (consulting-style decks), patched to run
# with a Nix Python and Nix fonts. A linkFarm of one named directory, shared by
# the claude-code home module and the cloud-kit package. See docs/adr/0082.
{ fetchFromGitHub
, linkFarm
, runCommand
, python3
, mupdf
, tesseract
, carlito
, gelasio
, liberation_ttf
}:
let
  # Tag v1.5.0, pinned by commit because a tag can move.
  src = fetchFromGitHub {
    owner = "brianlee0113";
    repo = "hire-your-mck";
    rev = "a246c09152489aaa2f24324f9332f97f16692600";
    hash = "sha256-Nppj7XQEq8AX8rKSXOioc4xRXV345kmhmH3YqnSuavc=";
  };

  # nixpkgs' pymupdf pulls in 1 GiB of OCR data for every language. The skill
  # only reads text, so keep the one language tesseract cannot build without.
  mupdfSmall = mupdf.override {
    tesseract = tesseract.override { enableLanguages = [ "eng" ]; };
  };

  python = python3.withPackages (ps: [
    ps.jsonschema
    ps.openpyxl
    ps.pillow
    (ps.pymupdf.override { mupdf = mupdfSmall; })
    ps.python-pptx
  ]);

  skill = runCommand "hire-your-mck-1.5.0" { passthru = { inherit python; }; } ''
    cp -rL --no-preserve=mode ${src}/plugin/skills/hire-your-mck $out
    cp ${src}/LICENSE $out/LICENSE
    # Its only use is a pip install.
    rm $out/scripts/requirements.txt

    # Each script carries its interpreter, so the model never picks a python.
    for script in check verify render; do
      sed -i '1i #!${python}/bin/python' "$out/scripts/$script.py"
      chmod +x "$out/scripts/$script.py"
    done

    substituteInPlace $out/SKILL.md \
      --replace-fail 'python <skill>/scripts/check.py' '<skill>/scripts/check.py' \
      --replace-fail 'python <skill>/scripts/verify.py' '<skill>/scripts/verify.py' \
      --replace-fail 'python <skill>/scripts/render.py' '<skill>/scripts/render.py' \
      --replace-fail \
        'Install if missing: `pip install python-pptx openpyxl jsonschema pillow` (Pillow measures text with the real fonts so nothing overflows; add `pymupdf` so `verify.py` can read PDF sources).' \
        'Run the scripts directly, without a `python` prefix: each one carries an interpreter with every dependency, so there is nothing to install.'
    substituteInPlace $out/scripts/verify.py \
      --replace-fail ' (pip install pymupdf)' ""

    # None of the upstream font directories exist on NixOS. Without a font file
    # the renderer guesses text widths and slides can overflow.
    substituteInPlace $out/scripts/renderer/measure.py \
      --replace-fail '"C:/Windows/Fonts",' \
        '"C:/Windows/Fonts", "${carlito}/share/fonts", "${gelasio}/share/fonts", "${liberation_ttf}/share/fonts",'

    if grep -rnE 'pip3? install|python3? <skill>' $out; then
      echo "hire-your-mck: upstream text still asks for pip or a python on PATH" >&2
      exit 1
    fi
  '';
in
linkFarm "hire-your-mck-skill" [
  { name = "hire-your-mck"; path = skill; }
]
// { inherit skill; }
