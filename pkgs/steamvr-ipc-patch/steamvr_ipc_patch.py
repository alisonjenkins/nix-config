"""Patch SteamVR's IPC robust-mutex code so a game quit cannot abort it.

ValveSoftware/SteamVR-for-Linux#1106: when a game disconnects, SteamVR can
zero a shared-memory mutex slot that is still linked on a thread's glibc
robust list. The next lock on that thread fails the check at
ipcposix.cpp:217 and vrcompositor aborts; unlocking the zeroed mutex
segfaults.

Two in-place changes, at sites found by byte pattern and pinned per build:

- lock: when the list head's first node does not point back at the head,
  reset the list to empty instead of asserting. The bad node is the first
  one, so nothing reachable past it is lost.
- unlock: unlink a node only when both neighbours still point at it;
  otherwise leave the list alone.

Only files whose sha256 is in patches.json are touched.
"""

import argparse
import hashlib
import json
import os
import re
import shutil
import struct
import sys

LOCK_CHECK = re.compile(
    rb"\x4c\x8b\x20"              # mov (%rax),%r12        first = head->next
    rb"\x48\x89\xc2"              # mov %rax,%rdx
    rb"\x49\x83\xe4\xfe"          # and $-2,%r12
    rb"\x49\x39\x44\x24\xf8"      # cmp %rax,-0x8(%r12)    first->prev == head?
    rb"\x75(.)",                  # jne <assert stub>
    re.S,
)
UNLINK = re.compile(
    rb"\x49\x8b\x54\x24\x20"      # mov 0x20(%r12),%rdx    next
    rb"\x66\x0f\xef\xc0"          # pxor %xmm0,%xmm0
    rb"\x49\x8b\x44\x24\x18"      # mov 0x18(%r12),%rax    prev
    rb"\x48\x83\xe2\xfe"          # and $-2,%rdx
    rb"\x48\x89\x42\xf8"          # mov %rax,-0x8(%rdx)    next->prev = prev
    rb"\x49\x8b\x54\x24\x20"      # mov 0x20(%r12),%rdx
    rb"\x48\x83\xe0\xfe"          # and $-2,%rax
    rb"\x48\x89\x10"              # mov %rdx,(%rax)        prev->next = next
)
UNLINK_LEN = 34
# The assert stub must hold the lock repair (11) and the unlink cave (46).
STUB_NEEDED = 57
ASSERT_LINE_217 = b"\xba\xd9\x00\x00\x00"  # mov $0xd9,%edx (line 217)


class PatchError(Exception):
    pass


def rel32(src_end, dst):
    return struct.pack("<i", dst - src_end)


def exec_segments(data):
    if data[:4] != b"\x7fELF" or data[4] != 2:
        raise PatchError("not a 64-bit ELF")
    phoff = struct.unpack_from("<Q", data, 0x20)[0]
    phnum = struct.unpack_from("<H", data, 0x38)[0]
    segs = []
    for i in range(phnum):
        p_type, p_flags, off, vaddr, _, filesz, _, _ = struct.unpack_from(
            "<IIQQQQQQ", data, phoff + i * 56)
        if p_type == 1 and p_flags & 1:
            segs.append((off, vaddr, filesz))
    return segs


def to_vaddr(segs, off):
    for s_off, s_va, s_sz in segs:
        if s_off <= off < s_off + s_sz:
            return off - s_off + s_va
    raise PatchError("offset 0x%x is not in an executable segment" % off)


def find_one(pattern, data, what):
    hits = list(pattern.finditer(data))
    if len(hits) != 1:
        raise PatchError("%s: expected 1 match, found %d" % (what, len(hits)))
    return hits[0]


def lock_repair(stub, insert):
    code = (b"\x48\x89\x00"       # mov %rax,(%rax)        head->next = head
            b"\x49\x89\xc4")      # mov %rax,%r12          first = head
    return code + b"\xe9" + rel32(stub + 11, insert)


def unlink_site(site, cave):
    code = (b"\x49\x8b\x4c\x24\x20"  # mov 0x20(%r12),%rcx   next (raw)
            b"\x49\x8b\x44\x24\x18"  # mov 0x18(%r12),%rax   prev (raw)
            b"\x66\x0f\xef\xc0"      # pxor %xmm0,%xmm0
            b"\x49\x8d\x7c\x24\x20"  # lea 0x20(%r12),%rdi   self
            b"\x48\x89\xca"          # mov %rcx,%rdx
            b"\x48\x83\xe2\xfe"      # and $-2,%rdx
            b"\x74\x06")             # je <site end>         next == 0
    code += b"\xe9" + rel32(site + 33, cave) + b"\x90"
    assert len(code) == UNLINK_LEN
    return code


def unlink_cave(cave, back):
    code = (b"\x4c\x8b\x4a\xf8"      # mov -0x8(%rdx),%r9
            b"\x49\x83\xe1\xfe"      # and $-2,%r9
            b"\x4c\x39\xcf"          # cmp %r9,%rdi
            b"\x75\x1c"              # jne back              next->prev != self
            b"\x48\x89\xc6"          # mov %rax,%rsi
            b"\x48\x83\xe6\xfe"      # and $-2,%rsi
            b"\x74\x13"              # je back               prev == 0
            b"\x4c\x8b\x06"          # mov (%rsi),%r8
            b"\x49\x83\xe0\xfe"      # and $-2,%r8
            b"\x4c\x39\xc7"          # cmp %r8,%rdi
            b"\x75\x07"              # jne back              prev->next != self
            b"\x48\x89\x42\xf8"      # mov %rax,-0x8(%rdx)   next->prev = prev
            b"\x48\x89\x0e")         # mov %rcx,(%rsi)       prev->next = next
    code += b"\xe9" + rel32(cave + len(code) + 5, back)
    assert len(code) == 46
    return code


def plan(data):
    """Return [(file_offset, old_bytes, new_bytes)] for one binary."""
    segs = exec_segments(data)
    chk = find_one(LOCK_CHECK, data, "lock check")
    jne_end_off = chk.end()
    stub_off = jne_end_off + struct.unpack("b", chk.group(1))[0]
    if stub_off <= jne_end_off:
        raise PatchError("assert stub is not after the lock check")
    stub = data[stub_off:stub_off + 0x50]
    if stub[0] != 0xe8 or ASSERT_LINE_217 not in stub[:16]:
        raise PatchError("assert stub at 0x%x does not look like line 217"
                         % stub_off)
    # The stub ends with `jmp <insert>`; everything before it is free.
    insert_off = jne_end_off
    stub_len = None
    for n in range(STUB_NEEDED - 5, len(stub) - 4):
        if stub[n] == 0xe9:
            tgt = stub_off + n + 5 + struct.unpack_from("<i", stub, n + 1)[0]
            if tgt == insert_off:
                stub_len = n + 5
                break
    if stub_len is None or stub_len < STUB_NEEDED:
        raise PatchError("assert stub too small or has no jump back")
    unl = find_one(UNLINK, data, "unlink")
    unl_off = unl.start()

    v_stub = to_vaddr(segs, stub_off)
    v_insert = to_vaddr(segs, insert_off)
    v_unl = to_vaddr(segs, unl_off)
    v_cave = v_stub + 11
    repair = lock_repair(v_stub, v_insert)
    cave = unlink_cave(v_cave, v_unl + UNLINK_LEN)
    pad = b"\xcc" * (stub_len - len(repair) - len(cave))
    return [
        (stub_off, data[stub_off:stub_off + stub_len],
         repair + cave + pad),
        (unl_off, data[unl_off:unl_off + UNLINK_LEN],
         unlink_site(v_unl, v_cave)),
    ]


def sha256(data):
    return hashlib.sha256(data).hexdigest()


def apply_plan(data, edits):
    out = bytearray(data)
    for off, old, new in edits:
        if bytes(out[off:off + len(old)]) != old:
            raise PatchError("bytes at 0x%x differ from expected" % off)
        out[off:off + len(new)] = new
    return bytes(out)


def cmd_generate(args):
    entries = {}
    for path in args.files:
        with open(path, "rb") as f:
            data = f.read()
        edits = plan(data)
        patched = apply_plan(data, edits)
        entries[os.path.basename(path)] = {
            "original_sha256": sha256(data),
            "patched_sha256": sha256(patched),
            "edits": [{"offset": "0x%x" % o, "old": a.hex(), "new": b.hex()}
                      for o, a, b in edits],
        }
        if args.out_dir:
            dst = os.path.join(args.out_dir, os.path.basename(path))
            with open(dst, "wb") as f:
                f.write(patched)
            shutil.copymode(path, dst)
    json.dump({"build": args.build, "files": entries}, sys.stdout,
              indent=2, sort_keys=True)
    print()
    return 0


def load_manifest(path):
    with open(path) as f:
        manifest = json.load(f)
    for entry in manifest["files"].values():
        entry["edits"] = [(int(e["offset"], 16), bytes.fromhex(e["old"]),
                           bytes.fromhex(e["new"])) for e in entry["edits"]]
    return manifest


def file_state(path, entry):
    if not os.path.exists(path):
        return "missing", None
    with open(path, "rb") as f:
        data = f.read()
    digest = sha256(data)
    if digest == entry["original_sha256"]:
        return "original", data
    if digest == entry["patched_sha256"]:
        return "patched", data
    return "unknown", data


def backup_path(args, name, digest):
    return os.path.join(args.backup_dir, "%s.%s" % (name, digest[:16]))


def cmd_status(args, manifest):
    rc = 0
    for name, entry in sorted(manifest["files"].items()):
        state, _ = file_state(os.path.join(args.bin_dir, name), entry)
        backup = backup_path(args, name, entry["original_sha256"])
        print("%s: %s (backup %s)" % (
            name, state, "present" if os.path.exists(backup) else "absent"))
        if state in ("unknown", "missing"):
            rc = 1
    return rc


def write_atomic(path, data, mode_from):
    tmp = path + ".steamvr-ipc-patch.tmp"
    with open(tmp, "wb") as f:
        f.write(data)
    shutil.copymode(mode_from, tmp)
    os.replace(tmp, path)


def refuse_if_running(args):
    if args.force_running:
        return
    for pid in os.listdir("/proc"):
        if not pid.isdigit():
            continue
        try:
            with open("/proc/%s/comm" % pid) as f:
                comm = f.read().strip()
        except OSError:
            continue
        if comm in ("vrserver", "vrcompositor", "vrmonitor"):
            raise PatchError("SteamVR is running (%s, pid %s); quit it first"
                             % (comm, pid))


def cmd_apply(args, manifest):
    todo = []
    for name, entry in sorted(manifest["files"].items()):
        path = os.path.join(args.bin_dir, name)
        state, data = file_state(path, entry)
        if state == "patched":
            print("%s: already patched" % name)
            continue
        if state != "original":
            raise PatchError(
                "%s: %s; this patch is only for SteamVR build %s. Nothing "
                "was changed." % (name, state, manifest["build"]))
        patched = apply_plan(data, entry["edits"])
        if sha256(patched) != entry["patched_sha256"]:
            raise PatchError("%s: patched hash mismatch" % name)
        todo.append((name, path, data, patched, entry))
    if args.dry_run:
        for name, _, _, _, entry in todo:
            print("%s: would patch %d sites" % (name, len(entry["edits"])))
        return 0
    if todo:
        refuse_if_running(args)
    os.makedirs(args.backup_dir, exist_ok=True)
    for name, path, data, patched, entry in todo:
        backup = backup_path(args, name, entry["original_sha256"])
        if not os.path.exists(backup):
            write_atomic(backup, data, path)
        write_atomic(path, patched, path)
        print("%s: patched (backup %s)" % (name, backup))
    return 0


def cmd_revert(args, manifest):
    todo = []
    for name, entry in sorted(manifest["files"].items()):
        path = os.path.join(args.bin_dir, name)
        state, _ = file_state(path, entry)
        if state != "patched":
            print("%s: %s, leaving it alone" % (name, state))
            continue
        backup = backup_path(args, name, entry["original_sha256"])
        with open(backup, "rb") as f:
            orig = f.read()
        if sha256(orig) != entry["original_sha256"]:
            raise PatchError("%s: backup %s is damaged" % (name, backup))
        todo.append((name, path, orig))
    if args.dry_run:
        for name, _, _ in todo:
            print("%s: would restore original" % name)
        return 0
    if todo:
        refuse_if_running(args)
    for name, path, orig in todo:
        write_atomic(path, orig, path)
        print("%s: restored original" % name)
    return 0


def default_bin_dir():
    home = os.path.expanduser("~")
    for root in ("/media/steam-games-1/Steam",
                 os.path.join(home, ".local/share/Steam")):
        d = os.path.join(root, "steamapps/common/SteamVR/bin/linux64")
        if os.path.isdir(d):
            return d
    return None


def main(argv=None):
    here = os.path.dirname(os.path.abspath(__file__))
    ap = argparse.ArgumentParser(prog="steamvr-ipc-patch")
    ap.add_argument("--manifest",
                    default=os.environ.get("STEAMVR_IPC_PATCH_MANIFEST",
                                           os.path.join(here, "patches.json")))
    ap.add_argument("--bin-dir", default=default_bin_dir(),
                    help="SteamVR bin/linux64 directory")
    ap.add_argument("--backup-dir", default=os.path.join(
        os.environ.get("XDG_STATE_HOME",
                       os.path.expanduser("~/.local/state")),
        "steamvr-ipc-patch"))
    sub = ap.add_subparsers(dest="cmd", required=True)
    sub.add_parser("status")
    for name in ("apply", "revert"):
        p = sub.add_parser(name)
        p.add_argument("--dry-run", action="store_true")
        p.add_argument("--force-running", action="store_true",
                       help="skip the SteamVR-is-running check")
    g = sub.add_parser("generate", help="developer: build a manifest")
    g.add_argument("--build", required=True)
    g.add_argument("--out-dir")
    g.add_argument("files", nargs="+")
    args = ap.parse_args(argv)
    try:
        if args.cmd == "generate":
            return cmd_generate(args)
        if not args.bin_dir:
            raise PatchError("SteamVR not found; pass --bin-dir")
        manifest = load_manifest(args.manifest)
        return {"status": cmd_status, "apply": cmd_apply,
                "revert": cmd_revert}[args.cmd](args, manifest)
    except (PatchError, OSError) as e:
        print("steamvr-ipc-patch: %s" % e, file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
