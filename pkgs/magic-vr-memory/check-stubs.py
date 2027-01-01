#!/usr/bin/env python3
"""Check generated stubs against the real classes using javap.

Run by hand after a Minecraft or NeoForge bump; the Nix build can't, since it has no Mojang jars.
Needs a JDK 21 on PATH and --real, a colon-separated classpath of an installed client's libraries
(neoforge-*-client.jar, the *-srg.jar and the rest) plus the pack's mod jars.

Compiles stubs/, then for every stub type compares with the real class on that classpath:
kind, access and static/final/abstract flags, supertypes, and for each stub member its name,
descriptor, modifiers and constant value. Stub members with no real counterpart are mismatches.
--partial is for stubs that leave out supertypes and constructors (pkgs/magic-vr-claims): what they
do declare must still match.

Exit 0 when every stub matches, 1 with a mismatch list otherwise, 2 on tool errors.
"""
import argparse
import os
import re
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
MODS = {'public', 'protected', 'private', 'static', 'final', 'abstract', 'default',
        'synchronized', 'native', 'transient', 'volatile'}
TYPE_MODS = {'public', 'protected', 'private', 'static', 'final', 'abstract'}
HEADER_RE = re.compile(r'^(?:[\w-]+ )*(class|interface|enum|@interface|record) ')


class CheckError(Exception):
    pass


def run(cmd: list[str]) -> str:
    proc = subprocess.run(cmd, capture_output=True, text=True, check=False)
    if proc.returncode != 0:
        raise CheckError(f'{cmd[0]} failed ({proc.returncode}): {proc.stderr.strip()[:400]}')
    return proc.stdout


def strip_generics(text: str) -> str:
    prev = None
    while prev != text:
        prev = text
        text = re.sub(r'<[^<>]*>', '', text)
    return text


def class_names(text: str) -> set[str]:
    return {t.strip() for t in strip_generics(text).replace(',', ' ').split() if t.strip()}


def parse_javap(text: str, simple: str) -> dict[str, object]:
    lines = text.splitlines()
    head = next((ln for ln in lines if HEADER_RE.match(ln.strip())), None)
    if head is None:
        raise CheckError('no class header in javap output')
    words = strip_generics(head.strip().rstrip('{').strip())
    tokens = words.split()
    kind = next(t for t in tokens if t in ('class', 'interface', 'enum', 'record', '@interface'))
    before = tokens[:tokens.index(kind)]
    supers = set()
    for kw in (' extends ', ' implements '):
        if kw in ' ' + words + ' ':
            part = (' ' + words + ' ').split(kw, 1)[1]
            part = re.split(r' implements | extends ', part)[0]
            supers |= class_names(part)
    supers -= {'java.lang.Object', 'java.lang.Record'} if kind == 'class' else set()
    header = {'kind': kind, 'mods': {t for t in before if t in TYPE_MODS}, 'supers': supers}
    members: dict[tuple[str, str], dict[str, object]] = {}
    i = lines.index(head) + 1
    while i < len(lines):
        ln = lines[i]
        if not (ln.startswith('  ') and not ln.startswith('   ') and ln.rstrip().endswith(';')):
            i += 1
            continue
        desc = None
        j = i + 1
        while j < len(lines) and lines[j].startswith('    '):
            if lines[j].strip().startswith('descriptor:'):
                desc = lines[j].strip()[len('descriptor:'):].strip()
            j += 1
        text_ = ln.strip()[:-1]
        if '(' in text_:
            pre = text_.split('(', 1)[0].split()
            name = pre[-1]
            if name == simple or name.endswith('$' + simple) or name.endswith('.' + simple):
                name = '<init>'
            key = (name, desc or '')
            members[key] = {'mods': {t for t in pre[:-1] if t in MODS}, 'const': None, 'kind': 'M'}
        else:
            body, _, const = text_.partition(' = ')
            pre = body.split()
            name = pre[-1]
            key = (name, desc or '')
            members[key] = {'mods': {t for t in pre[:-1] if t in MODS}, 'const': const or None, 'kind': 'F'}
        i = j
    return {'header': header, 'members': members}


def compile_src(src: Path, out: Path, classpath: str) -> None:
    out.mkdir(parents=True, exist_ok=True)
    files = sorted(str(p) for p in src.rglob('*.java'))
    listing = out / 'sources.txt'
    listing.write_text('\n'.join(files) + '\n', encoding='utf-8')
    run(['javac', '--release', '21', '-proc:none', '-encoding', 'UTF-8',
         '-d', str(out), '-cp', classpath, f'@{listing}'])


def stub_types(classes: Path) -> list[str]:
    out = []
    for p in sorted(classes.rglob('*.class')):
        name = p.relative_to(classes).with_suffix('').as_posix()
        if re.search(r'\$\d', name):
            continue
        out.append(name)
    return out


def find_inherited(key: tuple[str, str], real_dotted: str, real_cp: str, cache: dict) -> dict | None:
    """Look a member up in the real class's supertypes (javap -p lists only declared members)."""
    todo = [real_dotted]
    seen = set()
    while todo:
        cls = todo.pop(0)
        if cls in seen:
            continue
        seen.add(cls)
        if cls not in cache:
            cache[cls] = parse_javap(run(['javap', '-p', '-s', '-constants', '-cp', real_cp, cls]),
                                     simple_name(cls))
        parsed = cache[cls]
        if key in parsed['members']:
            return parsed['members'][key]
        todo.extend(sorted(parsed['header']['supers']))
    return None


def compare(name: str, stub: dict[str, object], real: dict[str, object],
            lookup=None, partial: bool = False) -> list[str]:
    problems = []
    sh, rh = stub['header'], real['header']
    if sh['kind'] != rh['kind']:
        problems.append(f'kind stub={sh["kind"]} real={rh["kind"]}')
    if sh['mods'] != rh['mods']:
        problems.append(f'flags stub={sorted(sh["mods"])} real={sorted(rh["mods"])}')
    if not (sh['supers'] <= rh['supers'] if partial else sh['supers'] == rh['supers']):
        problems.append(f'supertypes stub={sorted(sh["supers"])} real={sorted(rh["supers"])}')
    for key, sm in stub['members'].items():
        mname, desc = key
        # javap prints enums as "class ... extends java.lang.Enum" and enum ctors carry javac's implicit
        # (String, int) parameters with a flag that depends on constant bodies, so skip enum ctors
        if mname.startswith('$') or (mname == '<init>' and 'java.lang.Enum' in sh['supers']):
            continue
        # A private stub constructor can't be called from the mod: it only stands in for one whose
        # parameter types would need many more stubs.
        if mname == '<init>' and 'private' in sm['mods'] and key not in real['members']:
            continue
        if partial and key == ('<init>', '()V') and key not in real['members']:
            continue
        rm = real['members'].get(key)
        inherited = False
        if rm is None and lookup is not None:
            rm = lookup(key)
            inherited = True
        label = f'{mname}{desc}'
        if rm is None:
            problems.append(f'member {label} not in real class')
            continue
        sm_mods, rm_mods = sm['mods'], rm['mods']
        if inherited:
            # a stub re-declaring an interface default as a class method: ignore "default" on both sides
            sm_mods, rm_mods = sm_mods - {'default'}, rm_mods - {'default'}
        if sm_mods != rm_mods:
            problems.append(f'member {label} flags stub={sorted(sm["mods"])} real={sorted(rm["mods"])}')
        if sm['kind'] == 'F' and sm['const'] != rm['const']:
            problems.append(f'field {label} constant stub={sm["const"]} real={rm["const"]}')
    return problems


def simple_name(name: str) -> str:
    return name.rsplit('/', 1)[-1].rsplit('$', 1)[-1]


def main(argv: list[str] | None = None) -> int:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument('--src', default=str(HERE / 'stubs'))
    ap.add_argument('--real', required=True, help='colon-separated real classpath')
    ap.add_argument('--partial', action='store_true', help='allow missing supertypes and constructors')
    args = ap.parse_args(argv)
    real_cp = args.real
    try:
        workdir = tempfile.TemporaryDirectory()
        out = Path(workdir.name)
        compile_src(Path(args.src), out, real_cp)
        javap = 'javap'
        mismatches: list[str] = []
        types = stub_types(out)
        for name in types:
            dotted = name.replace('/', '.')
            stub = parse_javap(run([javap, '-p', '-s', '-constants', '-cp', str(out), dotted]),
                               simple_name(name))
            real = parse_javap(run([javap, '-p', '-s', '-constants', '-cp', real_cp, dotted]),
                               simple_name(name))
            cache: dict = {}
            lookup = (lambda key, d=dotted: find_inherited(key, d, real_cp, cache))
            for problem in compare(name, stub, real, lookup, args.partial):
                mismatches.append(f'{dotted}: {problem}')
    except CheckError as exc:
        print(f'check: {exc}', file=sys.stderr)
        return 2
    for line in mismatches:
        print(f'MISMATCH {line}')
    print(f'check: types={len(types)} mismatches={len(mismatches)}')
    return 1 if mismatches else 0


if __name__ == '__main__':
    sys.exit(main())
