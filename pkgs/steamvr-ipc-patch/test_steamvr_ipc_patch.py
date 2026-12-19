"""Tests for steamvr_ipc_patch against a synthetic ELF with the same code."""

import io
import json
import os
import struct
import tempfile
import unittest
from contextlib import redirect_stdout

import steamvr_ipc_patch as p

SEG_OFF = 0x1000
SEG_VADDR = 0x2000

LOCK_CHECK = bytes.fromhex("4c8b20" "4889c2" "4983e4fe" "49394424f8" "75")
STUB_BODY = bytes.fromhex(
    "e8bba3ffff" "bad9000000" "41b801000000" "b901000000"
    "4c8d0dfc43dcff" "4889c7" "31c0" "488d351809ddff" "e8f3a0ffff"
    "498b5424f8" "498b8600000000" "448b5dbc")
UNLINK = bytes.fromhex(
    "498b542420" "660fefc0" "498b442418" "4883e2fe" "488942f8"
    "498b542420" "4883e0fe" "488910")


def build_elf():
    """ELF header, one RX PT_LOAD, lock check, assert stub, unlink."""
    body = bytearray(b"\x90" * 0x200)
    pos = 0x10
    body[pos:pos + len(LOCK_CHECK)] = LOCK_CHECK
    jne_end = pos + len(LOCK_CHECK) + 1
    stub = 0x80
    body[jne_end - 1] = stub - jne_end
    body[stub:stub + len(STUB_BODY)] = STUB_BODY
    jmp_at = stub + len(STUB_BODY)
    body[jmp_at] = 0xe9
    body[jmp_at + 1:jmp_at + 5] = struct.pack("<i", jne_end - (jmp_at + 5))
    body[0x100:0x100 + len(UNLINK)] = UNLINK

    hdr = bytearray(SEG_OFF)
    hdr[0:5] = b"\x7fELF\x02"
    struct.pack_into("<Q", hdr, 0x20, 0x40)
    struct.pack_into("<H", hdr, 0x38, 1)
    struct.pack_into("<IIQQQQQQ", hdr, 0x40, 1, 5, SEG_OFF, SEG_VADDR,
                     SEG_VADDR, len(body), len(body), 0x1000)
    return bytes(hdr + body)


class PlanTest(unittest.TestCase):
    def test_plan_patches_stub_and_unlink(self):
        data = build_elf()
        edits = p.plan(data)
        self.assertEqual([e[0] for e in edits], [SEG_OFF + 0x80,
                                                 SEG_OFF + 0x100])
        for _, old, new in edits:
            self.assertEqual(len(old), len(new))
        stub_new = edits[0][2]
        # Lock repair jumps back to the insert just after the jne.
        rel = struct.unpack_from("<i", stub_new, 7)[0]
        jne_end = 0x10 + len(LOCK_CHECK) + 1
        self.assertEqual(SEG_VADDR + 0x80 + 11 + rel, SEG_VADDR + jne_end)
        # Unlink site jumps into the cave just after the repair.
        unl_new = edits[1][2]
        rel = struct.unpack_from("<i", unl_new, 29)[0]
        self.assertEqual(SEG_VADDR + 0x100 + 33 + rel, SEG_VADDR + 0x80 + 11)

    def test_refuses_second_match(self):
        data = bytearray(build_elf())
        data[SEG_OFF + 0x140:SEG_OFF + 0x140 + len(UNLINK)] = UNLINK
        with self.assertRaises(p.PatchError):
            p.plan(bytes(data))

    def test_refuses_non_elf(self):
        with self.assertRaises(p.PatchError):
            p.plan(b"not an elf" * 100)


class CliTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        root = self.tmp.name
        self.bin = os.path.join(root, "bin")
        os.mkdir(self.bin)
        self.lib = os.path.join(self.bin, "vrclient.so")
        self.orig = build_elf()
        with open(self.lib, "wb") as f:
            f.write(self.orig)
        out = io.StringIO()
        with redirect_stdout(out):
            p.main(["generate", "--build", "1", self.lib])
        self.manifest = os.path.join(root, "patches.json")
        with open(self.manifest, "w") as f:
            f.write(out.getvalue())
        self.base = ["--manifest", self.manifest, "--bin-dir", self.bin,
                     "--backup-dir", os.path.join(root, "backup")]

    def tearDown(self):
        self.tmp.cleanup()

    def run_cli(self, *args):
        out = io.StringIO()
        with redirect_stdout(out):
            rc = p.main(self.base + list(args))
        return rc, out.getvalue()

    def content(self):
        with open(self.lib, "rb") as f:
            return f.read()

    def test_dry_run_changes_nothing(self):
        rc, out = self.run_cli("apply", "--dry-run", "--force-running")
        self.assertEqual(rc, 0)
        self.assertIn("would patch", out)
        self.assertEqual(self.content(), self.orig)

    def test_apply_is_idempotent_and_reverts(self):
        self.assertEqual(self.run_cli("apply", "--force-running")[0], 0)
        patched = self.content()
        self.assertNotEqual(patched, self.orig)
        rc, out = self.run_cli("apply", "--force-running")
        self.assertEqual((rc, self.content()), (0, patched))
        self.assertIn("already patched", out)
        self.assertIn("patched", self.run_cli("status")[1])
        self.assertEqual(self.run_cli("revert", "--force-running")[0], 0)
        self.assertEqual(self.content(), self.orig)

    def test_refuses_unknown_build(self):
        with open(self.lib, "ab") as f:
            f.write(b"x")
        before = self.content()
        self.assertEqual(self.run_cli("apply", "--force-running")[0], 1)
        self.assertEqual(self.content(), before)

    def test_manifest_round_trips(self):
        with open(self.manifest) as f:
            raw = json.load(f)
        self.assertEqual(raw["build"], "1")
        self.assertEqual(len(raw["files"]["vrclient.so"]["edits"]), 2)


if __name__ == "__main__":
    unittest.main()
