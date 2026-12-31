"""Pack class and resource trees into a jar, reproducibly: sorted entries, fixed 1980 timestamps.

usage: python3 -I pack.py OUT.jar DIR [DIR ...]
Later directories do not override earlier ones; a duplicate name is an error.
"""
import os
import sys
import zipfile

FIXED = (1980, 1, 1, 0, 0, 0)


def collect(dirs):
    names = {}
    for root in dirs:
        for base, _, files in os.walk(root):
            for f in files:
                full = os.path.join(base, f)
                arc = os.path.relpath(full, root).replace(os.sep, "/")
                if arc in names:
                    raise SystemExit(f"duplicate entry {arc}")
                names[arc] = full
    return names


def main():
    out, dirs = sys.argv[1], sys.argv[2:]
    names = collect(dirs)
    manifest = b"Manifest-Version: 1.0\r\nCreated-By: magicvrmemory build (pack.py)\r\n\r\n"
    with zipfile.ZipFile(out, "w", zipfile.ZIP_DEFLATED) as zf:
        entries = [("META-INF/MANIFEST.MF", None)] + sorted(names.items())
        for arc, full in entries:
            info = zipfile.ZipInfo(arc, date_time=FIXED)
            info.external_attr = 0o644 << 16
            info.compress_type = zipfile.ZIP_DEFLATED
            if full is None:
                zf.writestr(info, manifest)
            else:
                with open(full, "rb") as fh:
                    zf.writestr(info, fh.read())
    print(f"wrote {out} with {len(entries)} entries")


if __name__ == "__main__":
    main()
