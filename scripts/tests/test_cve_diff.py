"""Tests for scripts/cve_diff.py.

Run: python3 -m unittest discover -s scripts/tests -p 'test_cve_diff.py'
"""

from __future__ import annotations

import http.client
import io
import json
import sys
import tempfile
import unittest
from contextlib import redirect_stdout
from pathlib import Path
from unittest import mock

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))
import cve_diff  # noqa: E402


def drv(pname, version):
    return f"/nix/store/x-{pname}-{version}.drv"


def item(pname, version, cves, scores=None):
    return {
        "name": f"{pname}-{version}",
        "pname": pname,
        "version": version,
        "derivation": drv(pname, version),
        "affected_by": cves,
        "whitelisted": [],
        "cvssv3_basescore": scores or {},
        "description": {},
    }


class CveDiffTest(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def write(self, name, items):
        p = self.dir / name
        p.write_text(json.dumps(items))
        return p

    def run_diff(self, base, head, *extra):
        out = io.StringIO()
        with redirect_stdout(out):
            rc = cve_diff.main([str(self.write("base.json", base)), str(self.write("head.json", head)), *extra])
        return rc, out.getvalue()

    def test_same_cve_after_version_bump_is_not_new(self):
        rc, out = self.run_diff(
            [item("openssl", "3.5.1", ["CVE-2026-1"], {"CVE-2026-1": 9.8})],
            [item("openssl", "3.5.2", ["CVE-2026-1"], {"CVE-2026-1": 9.8})],
        )
        self.assertEqual(rc, 0)
        self.assertIn("No new CVE fails the gate (CVSSv3 7.0+, or a Rust crate advisory)", out)

    def test_new_high_cve_fails(self):
        rc, out = self.run_diff(
            [],
            [item("curl", "8.20.0", ["CVE-2026-2"], {"CVE-2026-2": 7.5})],
        )
        self.assertEqual(rc, 1)
        self.assertIn("1 new CVE(s) that fail the gate", out)
        self.assertIn("| curl | 8.20.0 | [CVE-2026-2]", out)

    def test_new_medium_and_unscored_warn_only(self):
        rc, out = self.run_diff(
            [],
            [
                item("zlib", "1.3", ["CVE-2026-3"], {"CVE-2026-3": 5.3}),
                item("expat", "2.7", ["CVE-2026-4"]),
            ],
        )
        self.assertEqual(rc, 0)
        self.assertIn("New, not scored", out)
        self.assertIn("| expat | 2.7 | [CVE-2026-4](https://nvd.nist.gov/vuln/detail/CVE-2026-4) | unscored |", out)
        self.assertIn("New, below the gate", out)

    def test_cve_moving_to_another_package_is_new(self):
        rc, _ = self.run_diff(
            [item("libxml2", "2.14", ["CVE-2026-5"], {"CVE-2026-5": 8.1})],
            [item("libxslt", "1.1", ["CVE-2026-5"], {"CVE-2026-5": 8.1})],
        )
        self.assertEqual(rc, 1)

    def test_fixed_cves_are_listed(self):
        rc, out = self.run_diff(
            [item("glibc", "2.42", ["CVE-2026-6"], {"CVE-2026-6": 7.8})],
            [],
        )
        self.assertEqual(rc, 0)
        self.assertIn("Fixed by this change (1)", out)

    def test_threshold_is_configurable(self):
        base, head = [], [item("bash", "5.3", ["CVE-2026-7"], {"CVE-2026-7": 9.1})]
        self.assertEqual(self.run_diff(base, head, "--threshold", "9.5")[0], 0)
        self.assertEqual(self.run_diff(base, head, "--threshold", "9.0")[0], 1)

    def test_summary_file_is_appended(self):
        summary = self.dir / "summary.md"
        summary.write_text("before\n")
        self.run_diff([], [], "--summary", str(summary))
        self.assertTrue(summary.read_text().startswith("before\n## CVE scan (vulnix)"))

    def test_bad_input_exits_2(self):
        bad = self.dir / "bad.json"
        bad.write_text("{}")
        good = self.write("good.json", [])
        with redirect_stdout(io.StringIO()):
            self.assertEqual(cve_diff.main([str(bad), str(good)]), 2)
            self.assertEqual(cve_diff.main([str(self.dir / "missing.json"), str(good)]), 2)

    def whitelist(self, text):
        p = self.dir / "wl.toml"
        p.write_text(text)
        return p

    def check(self, text, today="2026-11-23"):
        err = io.StringIO()
        with redirect_stdout(io.StringIO()), mock.patch("sys.stderr", err):
            rc = cve_diff.main(["--check-whitelist", str(self.whitelist(text)), "--today", today])
        return rc, err.getvalue()

    def test_valid_whitelist_passes(self):
        rc, err = self.check(
            '["openssl"]\ncve = ["CVE-2026-1"]\nuntil = "2027-01-15"\ncomment = "QUIC server only"\n'
        )
        self.assertEqual((rc, err), (0, ""))

    def test_empty_whitelist_passes(self):
        self.assertEqual(self.check("# nothing accepted\n")[0], 0)

    def test_whitelist_rejects_broad_or_open_ended_entries(self):
        rc, err = self.check(
            '["*"]\ncve = ["CVE-2026-1"]\nuntil = "2027-01-01"\ncomment = "x"\n'
            '["curl"]\ncomment = "all of curl"\nuntil = "2027-01-01"\n'
            '["zlib"]\ncve = ["CVE-2026-2"]\nuntil = "2027-01-01"\n'
            '["expat"]\ncve = ["CVE-2026-3"]\ncomment = "x"\n'
            '["bash"]\ncve = ["CVE-2026-4"]\ncomment = "x"\nuntil = "2027-06-01"\n'
        )
        self.assertEqual(rc, 2)
        self.assertIn('["*"]: must name one exact package', err)
        self.assertIn('["curl"]: needs a non-empty cve list', err)
        self.assertIn('["zlib"]: needs a comment', err)
        self.assertIn('["expat"]: needs an until date', err)
        self.assertIn('["bash"]: until 2027-06-01 is more than 90 days away', err)

    def test_expired_exception_fails_even_when_base_has_it(self):
        report = [item("openssl", "3.5", ["CVE-2026-1"], {"CVE-2026-1": 9.8})]
        wl = self.whitelist('["openssl"]\ncve = ["CVE-2026-1"]\nuntil = "2026-11-01"\ncomment = "x"\n')
        rc, out = self.run_diff(report, report, "--whitelist", str(wl), "--today", "2026-11-23")
        self.assertEqual(rc, 1)
        self.assertIn("1 accepted CVE(s) whose exception", out)

    def test_expired_version_selector_covers_only_that_version(self):
        report = [item("openssl", "3.5", ["CVE-2026-1"], {"CVE-2026-1": 9.8})]
        wl = self.whitelist('["openssl-3.0"]\ncve = ["CVE-2026-1"]\nuntil = "2026-11-01"\ncomment = "x"\n')
        rc, _ = self.run_diff(report, report, "--whitelist", str(wl), "--today", "2026-11-23")
        self.assertEqual(rc, 0)
        wl = self.whitelist('["openssl-3.5"]\ncve = ["CVE-2026-1"]\nuntil = "2026-11-01"\ncomment = "x"\n')
        rc, _ = self.run_diff(report, report, "--whitelist", str(wl), "--today", "2026-11-23")
        self.assertEqual(rc, 1)

    def test_has_expired(self):
        def has(text):
            with redirect_stdout(io.StringIO()):
                return cve_diff.main(["--has-expired", str(self.whitelist(text)), "--today", "2026-11-23"])
        self.assertEqual(has('["a"]\ncve = ["CVE-1"]\nuntil = "2026-11-01"\ncomment = "x"\n'), 0)
        self.assertEqual(has('["a"]\ncve = ["CVE-1"]\nuntil = "2026-12-01"\ncomment = "x"\n'), 1)
        self.assertEqual(has(""), 1)

    def test_exception_in_date_does_not_fail(self):
        report = [item("openssl", "3.5", ["CVE-2026-1"], {"CVE-2026-1": 9.8})]
        wl = self.whitelist('["openssl"]\ncve = ["CVE-2026-1"]\nuntil = "2026-12-01"\ncomment = "x"\n')
        rc, _ = self.run_diff(report, report, "--whitelist", str(wl), "--today", "2026-11-23")
        self.assertEqual(rc, 0)

    def intel(self, kev=(), epss=None, error=None):
        p = self.dir / "intel.json"
        data = {"kev": list(kev), "epss": epss or {}}
        if error:
            data["error"] = error
        p.write_text(json.dumps(data))
        return ["--intel", str(p)]

    def test_new_kev_cve_fails_whatever_its_score(self):
        head = [item("expat", "2.7", ["CVE-2026-8"], {"CVE-2026-8": 5.3}), item("zlib", "1.3", ["CVE-2026-9"])]
        rc, out = self.run_diff([], head, *self.intel(kev=["CVE-2026-8", "CVE-2026-9"]))
        self.assertEqual(rc, 1)
        self.assertIn("2 new CVE(s) that fail the gate (CVSSv3 7.0+, in CISA KEV, or EPSS 10%+, or a Rust crate advisory)", out)
        self.assertIn("- expat CVE-2026-8: known exploited (CISA KEV)", out)
        self.assertIn("| zlib | 1.3 | [CVE-2026-9](https://nvd.nist.gov/vuln/detail/CVE-2026-9) | unscored | - | yes |", out)

    def test_new_high_epss_cve_fails(self):
        head = [item("expat", "2.7", ["CVE-2026-8"], {"CVE-2026-8": 4.0})]
        rc, out = self.run_diff([], head, *self.intel(epss={"CVE-2026-8": 0.42}))
        self.assertEqual(rc, 1)
        self.assertIn("- expat CVE-2026-8: EPSS 42%", out)
        self.assertEqual(self.run_diff([], head, *self.intel(epss={"CVE-2026-8": 0.42}), "--epss-threshold", "0.5")[0], 0)

    def test_low_epss_medium_cve_passes(self):
        head = [item("expat", "2.7", ["CVE-2026-8"], {"CVE-2026-8": 5.0})]
        rc, out = self.run_diff([], head, *self.intel(epss={"CVE-2026-8": 0.01}))
        self.assertEqual(rc, 0)
        self.assertIn("| 1.0% |  |", out)

    def test_failing_are_ordered_by_exploitation_likelihood(self):
        head = [
            item("a", "1", ["CVE-2026-10"], {"CVE-2026-10": 9.9}),
            item("b", "1", ["CVE-2026-11"], {"CVE-2026-11": 7.0}),
            item("c", "1", ["CVE-2026-12"], {"CVE-2026-12": 8.0}),
        ]
        _, out = self.run_diff([], head, *self.intel(kev=["CVE-2026-11"], epss={"CVE-2026-12": 0.3}))
        self.assertLess(out.index("| b |"), out.index("| c |"))
        self.assertLess(out.index("| c |"), out.index("| a |"))

    def test_pre_existing_kev_cve_is_listed_not_failed(self):
        report = [item("openssl", "3.5", ["CVE-2026-1"], {"CVE-2026-1": 5.0})]
        rc, out = self.run_diff(report, report, *self.intel(kev=["CVE-2026-1"]))
        self.assertEqual(rc, 0)
        self.assertIn("Known exploited, already on the base and still open (1)", out)

    def test_intel_outage_falls_back_to_cvss_loudly(self):
        head = [item("expat", "2.7", ["CVE-2026-8"], {"CVE-2026-8": 5.0})]
        err = io.StringIO()
        with mock.patch("sys.stderr", err):
            rc, out = self.run_diff([], head, *self.intel(error="could not fetch KEV/EPSS data (timeout)"))
        self.assertEqual(rc, 0)
        self.assertIn("> [!WARNING]", out)
        self.assertIn("No new CVE fails the gate (CVSSv3 7.0+, or a Rust crate advisory)", out)
        self.assertIn("judging by CVSS alone", err.getvalue())

    def test_fetch_intel_failure_is_an_outage_not_a_crash(self):
        with mock.patch.object(cve_diff, "_get_json", side_effect=OSError("no route")):
            intel = cve_diff.fetch_intel({"CVE-2026-1"})
        self.assertIn("no route", intel.error)
        self.assertEqual(intel.kev, set())

    def test_fetch_intel_cut_short_response_is_an_outage(self):
        cut = http.client.IncompleteRead(b"{", 100)
        with mock.patch.object(cve_diff, "_get_json", side_effect=cut):
            intel = cve_diff.fetch_intel({"CVE-2026-1"})
        self.assertIn("IncompleteRead", intel.error)
        self.assertEqual(intel.epss, {})

    def test_fetch_intel_batches_epss(self):
        cves = {f"CVE-2026-{i}" for i in range(120)} | {"not-a-cve"}
        calls = []

        def fake(url):
            calls.append(url)
            if url == cve_diff.KEV_URL:
                return {"vulnerabilities": [{"cveID": "CVE-2026-3"}]}
            asked = cve_diff.urllib.parse.parse_qs(cve_diff.urllib.parse.urlparse(url).query)["cve"][0].split(",")
            return {"data": [{"cve": c, "epss": "0.5"} for c in asked]}

        with mock.patch.object(cve_diff, "_get_json", side_effect=fake):
            intel = cve_diff.fetch_intel(cves)
        self.assertIsNone(intel.error)
        self.assertEqual(intel.kev, {"CVE-2026-3"})
        self.assertEqual(len(intel.epss), 120)
        self.assertEqual(len(calls), 1 + 3)

    def closures(self, side, hosts):
        d = self.dir / f"closures-{side}"
        d.mkdir()
        for host, paths in hosts.items():
            (d / host).write_text("\n".join(paths) + "\n")
        return str(d)

    def test_findings_are_attributed_to_hosts(self):
        base = [item("glibc", "2.42", ["CVE-2026-6"], {"CVE-2026-6": 7.8}), item("zlib", "1.3", ["CVE-2026-3"], {"CVE-2026-3": 5.0})]
        head = [item("curl", "8.20", ["CVE-2026-2"], {"CVE-2026-2": 7.5}), item("zlib", "1.3", ["CVE-2026-3"], {"CVE-2026-3": 5.0})]
        rc, out = self.run_diff(
            base,
            head,
            "--base-closures",
            self.closures("base", {"desk": [drv("glibc", "2.42"), drv("zlib", "1.3")], "srv": [drv("zlib", "1.3")]}),
            "--head-closures",
            self.closures("head", {"desk": [drv("zlib", "1.3")], "srv": [drv("curl", "8.20"), drv("zlib", "1.3")]}),
        )
        self.assertEqual(rc, 1)
        self.assertIn("Scanned 2 host(s)", out)
        self.assertIn("| desk | 0 | 0 | 1 | 1 | 0 |", out)
        self.assertIn("| srv | 1 | 1 | 0 | 1 | 0 |", out)
        self.assertIn("| curl | 8.20 | [CVE-2026-2](https://nvd.nist.gov/vuln/detail/CVE-2026-2) | 7.5 | srv |", out)
        self.assertIn("| glibc | 2.42 | [CVE-2026-6](https://nvd.nist.gov/vuln/detail/CVE-2026-6) | 7.8 | desk |", out)

    def test_cve_new_to_a_host_fails_even_when_another_host_had_it(self):
        curl = item("curl", "8.20", ["CVE-2026-2"], {"CVE-2026-2": 7.5})
        rc, out = self.run_diff(
            [curl],
            [curl],
            "--base-closures", self.closures("base", {"desk": [drv("curl", "8.20")], "srv": []}),
            "--head-closures", self.closures("head", {"desk": [drv("curl", "8.20")], "srv": [drv("curl", "8.20")]}),
        )
        self.assertEqual(rc, 1)
        self.assertIn("| desk | 0 | 0 | 0 | 1 | 0 |", out)
        self.assertIn("| srv | 1 | 1 | 0 | 0 | 0 |", out)
        self.assertIn("| curl | 8.20 | [CVE-2026-2](https://nvd.nist.gov/vuln/detail/CVE-2026-2) | 7.5 | srv |", out)
        self.assertIn("- curl CVE-2026-2: CVSS 7.5; new on srv, already on desk on the base", out)

    def test_cve_gone_from_one_host_is_fixed_there(self):
        zlib = item("zlib", "1.3", ["CVE-2026-3"], {"CVE-2026-3": 5.0})
        rc, out = self.run_diff(
            [zlib],
            [zlib],
            "--base-closures", self.closures("base", {"desk": [drv("zlib", "1.3")], "srv": [drv("zlib", "1.3")]}),
            "--head-closures", self.closures("head", {"desk": [drv("zlib", "1.3")], "srv": []}),
        )
        self.assertEqual(rc, 0)
        self.assertIn("| srv | 0 | 0 | 1 | 0 | 0 |", out)
        self.assertIn("### Fixed by this change (1)", out)
        self.assertIn("| 5.0 | srv |", out)

    def test_new_on_a_host_is_judged_by_that_hosts_runtime(self):
        # gcc runs on desk, but on srv, where it is new, it is only used to build.
        gcc = item("gcc", "14", ["CVE-2026-20"], {"CVE-2026-20": 9.8})
        rc, out = self.run_diff(
            [gcc],
            [gcc],
            "--base-closures", self.closures("base", {"desk": [drv("gcc", "14")], "srv": []}),
            "--head-closures", self.closures("head", {"desk": [drv("gcc", "14")], "srv": [drv("gcc", "14")]}),
            "--runtime", self.runtime_dirs({"desk": ["gcc-14"], "srv": ["glibc-2.42"]}),
        )
        self.assertEqual(rc, 0)
        self.assertIn("| srv | 1 | 0 | 0 | 0 | 0 |", out)
        self.assertIn("New, build-time only (1, not failing)", out)
        self.assertIn("| build only | srv |", out)

    def test_equal_derivations_at_other_paths_are_attributed(self):
        # vulnix keeps one path for derivations with the same name and patches.
        kept, other = "/nix/store/" + "a" * 32 + "-zlib-1.3.drv", "/nix/store/" + "b" * 32 + "-zlib-1.3.drv"
        f = cve_diff.Finding("zlib", "CVE-2026-3", 5.0, ("1.3",), drvs=(kept,))
        closures = {"desk": {kept}, "srv": {other}, "vm": {"/nix/store/" + "c" * 32 + "-zlib-1.4.drv"}}
        out = cve_diff.attribute({("zlib", "CVE-2026-3"): f}, closures)
        self.assertEqual(out[("zlib", "CVE-2026-3")].hosts, ("desk", "srv"))

    def test_closures_must_come_in_pairs(self):
        with redirect_stdout(io.StringIO()), mock.patch("sys.stderr", io.StringIO()), self.assertRaises(SystemExit):
            cve_diff.main([str(self.write("b.json", [])), str(self.write("h.json", [])), "--head-closures", str(self.dir)])

    def test_summary_can_go_to_several_files(self):
        a, b = self.dir / "a.md", self.dir / "b.md"
        self.run_diff([], [], "--summary", str(a), "--summary", str(b))
        self.assertEqual(a.read_text(), b.read_text())

    def runtime_dirs(self, runtime):
        """Closures where every finding's drv is on host srv, plus runtime listings."""
        h = "0" * 32
        rt = self.dir / "runtime"
        rt.mkdir()
        for host, names in runtime.items():
            (rt / host).write_text("".join(f"/nix/store/{h}-{n}\n" for n in names))
        return str(rt)

    def gate_with_runtime(self, head, runtime, *extra):
        closures = {"srv": [d for i in head for d in [i["derivation"]]]}
        return self.run_diff(
            [],
            head,
            "--base-closures", self.closures("base", {"srv": []}),
            "--head-closures", self.closures("head", closures),
            "--runtime", self.runtime_dirs(runtime),
            *extra,
        )

    def test_in_runtime_matches_name_and_version(self):
        names = {"curl-8.20.0-bin", "python3.13-requests-2.32.3", "curl-impersonate-1.0"}
        self.assertTrue(cve_diff.in_runtime("curl", names))
        self.assertTrue(cve_diff.in_runtime("python3.13-requests", names))
        self.assertFalse(cve_diff.in_runtime("python3.13-req", names))
        self.assertFalse(cve_diff.in_runtime("gcc", names))
        self.assertFalse(cve_diff.in_runtime("curl-impersonate-1", {"curl-impersonate-10"}))

    def test_build_only_high_cve_does_not_fail(self):
        head = [item("gcc", "14", ["CVE-2026-20"], {"CVE-2026-20": 9.8})]
        rc, out = self.gate_with_runtime(head, {"srv": ["glibc-2.42", "openssl-3.5.1"]})
        self.assertEqual(rc, 0)
        self.assertIn("New, build-time only (1, not failing)", out)
        self.assertIn("| build only | srv |", out)

    def test_runtime_high_cve_fails(self):
        head = [item("openssl", "3.5.2", ["CVE-2026-21"], {"CVE-2026-21": 9.8})]
        rc, out = self.gate_with_runtime(head, {"srv": ["openssl-3.5.1-bin"]})
        self.assertEqual(rc, 1)
        self.assertIn("| yes | srv |", out)

    def test_build_only_kev_cve_still_fails(self):
        head = [item("gcc", "14", ["CVE-2026-20"], {"CVE-2026-20": 5.0})]
        rc, out = self.gate_with_runtime(head, {"srv": []}, *self.intel(kev=["CVE-2026-20"]))
        self.assertEqual(rc, 1)
        self.assertIn("known exploited (CISA KEV), though build-time only", out)

    def test_host_without_runtime_data_is_unknown_and_fails(self):
        head = [item("gcc", "14", ["CVE-2026-20"], {"CVE-2026-20": 9.8})]
        rc, out = self.gate_with_runtime(head, {"other": []})
        self.assertEqual(rc, 1)
        self.assertIn("| unknown | srv |", out)

    def test_json_output(self):
        out_json = self.dir / "out.json"
        head = [item("gcc", "14", ["CVE-2026-20"], {"CVE-2026-20": 9.8})]
        self.gate_with_runtime(head, {"srv": []}, "--json", str(out_json))
        data = json.loads(out_json.read_text())
        self.assertEqual(data["hosts"], ["srv"])
        [f] = data["build_only"]
        self.assertEqual((f["cve"], f["runtime"], f["alert"], f["hosts"]), ("CVE-2026-20", "build", False, ["srv"]))

    def test_status_mode_lists_open_findings_and_never_fails(self):
        out_json = self.dir / "status.json"
        report = self.write("status-in.json", [item("curl", "8", ["CVE-2026-2"], {"CVE-2026-2": 9.8})])
        out = io.StringIO()
        with redirect_stdout(out):
            rc = cve_diff.main(["--status", str(report), "--json", str(out_json)])
        self.assertEqual(rc, 0)
        self.assertIn("1 open finding(s), 1 that would fail the gate", out.getvalue())
        data = json.loads(out_json.read_text())
        self.assertTrue(data["open"][0]["alert"])
        self.assertNotIn("failing", data)

    def test_status_summary_lists_the_other_findings_too(self):
        # The tracking issue cuts its tables to fit and points to this summary.
        report = self.write("status-in.json", [item("curl", "8", ["CVE-2026-2"], {"CVE-2026-2": 9.8}),
                                               item("zlib", "1", ["CVE-2026-3"], {"CVE-2026-3": 5.0})])
        out = io.StringIO()
        with redirect_stdout(out):
            cve_diff.main(["--status", str(report)])
        self.assertIn("1 other open finding(s) that run on a host, or may", out.getvalue())
        self.assertIn("| zlib | 1 |", out.getvalue())


class CrateCase(unittest.TestCase):
    """A Rust crate source is judged by OSV, not by vulnix's name match."""

    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.dir = Path(self.tmp.name)

    def tearDown(self):
        self.tmp.cleanup()

    def store(self, name, text="", salt="a"):
        p = self.dir / f"{salt * 32}-{name}"
        p.write_text(text)
        return str(p)

    def crate(self, pname, version, url=None):
        url = url or f"https://crates.io/api/v1/crates/{pname}/{version}/download"
        tar = self.store(f"crate-{pname}-{version}.tar.gz.drv", url)
        return self.store(f"{pname}-{version}.drv", f'Derive([("{tar}",["out"])])')

    def entry(self, pname, version, cves, path):
        return item(pname, version, cves, {c: 9.8 for c in cves}) | {"derivation": path}

    def run_head(self, items, osv, base=(), extra=()):
        for name, value in (("base.json", list(base)), ("head.json", items)):
            (self.dir / name).write_text(json.dumps(value))
        intel = self.dir / "intel.json"
        intel.write_text(json.dumps({"kev": [], "epss": {}} | ({} if osv is None else {"osv": osv})))
        out = io.StringIO()
        with redirect_stdout(out):
            rc = cve_diff.main(
                [str(self.dir / "base.json"), str(self.dir / "head.json"), "--intel", str(intel), *extra]
            )
        return rc, out.getvalue()


class CrateNameClashTest(CrateCase):
    def test_clash_is_dropped_and_reported(self):
        items = [self.entry("hyper", "1.9.0", ["CVE-2024-1"], self.crate("hyper", "1.9.0"))]
        rc, out = self.run_head(items, {"hyper 1.9.0": []})
        self.assertEqual(rc, 0)
        self.assertIn("hyper 1.9.0 CVE-2024-1", out)
        self.assertNotIn("| hyper |", out)

    def test_cve_that_osv_lists_is_kept(self):
        items = [self.entry("cmov", "0.5.3", ["CVE-2026-1"], self.crate("cmov", "0.5.3"))]
        rc, _ = self.run_head(items, {"cmov 0.5.3": ["GHSA-x", "CVE-2026-1"]})
        self.assertEqual(rc, 1)

    def test_no_osv_answer_keeps_the_finding(self):
        items = [self.entry("hyper", "1.9.0", ["CVE-2024-1"], self.crate("hyper", "1.9.0"))]
        for osv in (None, {}):
            self.assertEqual(self.run_head(items, osv)[0], 1)

    def test_package_that_is_not_a_crate_is_kept(self):
        path = self.store("prometheus-3.1.0.drv", "Derive([])")
        items = [self.entry("prometheus", "3.1.0", ["CVE-2026-2"], path)]
        self.assertEqual(self.run_head(items, {"prometheus 3.1.0": []})[0], 1)

    def test_tarball_from_elsewhere_is_not_a_crate(self):
        path = self.crate("foo", "1.0.0", url="https://example.org/foo.tar.gz")
        items = [self.entry("foo", "1.0.0", ["CVE-2026-3"], path)]
        self.assertEqual(self.run_head(items, {"foo 1.0.0": []})[0], 1)

    def test_same_named_non_crate_in_a_closure_keeps_the_finding(self):
        # vulnix reports one derivation for all that share a name.
        path = self.crate("hyper", "1.9.0")
        other = self.store("hyper-1.9.0.drv", "Derive([])", salt="b")
        for side, paths in (("base-closures", []), ("head-closures", [path, other])):
            (self.dir / side).mkdir()
            (self.dir / side / "h").write_text("\n".join(paths))
        items = [self.entry("hyper", "1.9.0", ["CVE-2024-1"], path)]
        rc, _ = self.run_head(
            items,
            {"hyper 1.9.0": []},
            extra=["--base-closures", str(self.dir / "base-closures"),
                   "--head-closures", str(self.dir / "head-closures")],
        )
        self.assertEqual(rc, 1)

    def test_only_the_affected_version_stays(self):
        items = [
            self.entry("tokio", v, ["CVE-2023-1"], self.crate("tokio", v)) for v in ("1.18.0", "1.53.1")
        ]
        rc, out = self.run_head(items, {"tokio 1.18.0": ["CVE-2023-1"], "tokio 1.53.1": []})
        self.assertEqual(rc, 1)
        self.assertIn("| tokio | 1.18.0 |", out)

    def test_status_mode_filters_too(self):
        report = self.dir / "r.json"
        report.write_text(json.dumps(
            [self.entry("yoke", "0.8.1", ["CVE-2026-4"], self.crate("yoke", "0.8.1"))]))
        intel = self.dir / "intel.json"
        intel.write_text(json.dumps({"kev": [], "epss": {}, "osv": {"yoke 0.8.1": []}}))
        found = self.dir / "status.json"
        with redirect_stdout(io.StringIO()):
            cve_diff.main(["--status", str(report), "--intel", str(intel), "--json", str(found)])
        self.assertNotIn("CVE-2026-4", json.dumps(json.loads(found.read_text()).get("open")))


def adv(ident, kind="vulnerability", *aliases):
    return {"id": ident, "ids": [ident, *aliases], "kind": kind}


class CrateAdvisoryTest(CrateCase):
    """OSV advisories on crate sources are findings, with or without a CVE."""

    def scan(self, crates, osv, base=(), whitelist=None, runtime=False, mode="diff"):
        """crates/base: (pname, version) pairs in the head/base closure."""
        for side, wanted in (("head-closures", crates), ("base-closures", base)):
            (self.dir / side).mkdir(exist_ok=True)
            paths = [self.tarball(*c) for c in wanted]
            (self.dir / side / "h").write_text("\n".join(paths))
        extra = ["--head-closures", str(self.dir / "head-closures")]
        if runtime:
            (self.dir / "runtime").mkdir(exist_ok=True)
            (self.dir / "runtime" / "h").write_text(self.store("unrelated-1.0"))
            extra += ["--runtime", str(self.dir / "runtime")]
        if whitelist:
            (self.dir / "w.toml").write_text(whitelist)
            extra += ["--whitelist", str(self.dir / "w.toml"), "--today", "2026-12-30"]
        found = self.dir / "found.json"
        extra += ["--json", str(found)]
        (self.dir / "head.json").write_text("[]")
        (self.dir / "base.json").write_text("[]")
        intel = self.dir / "intel.json"
        intel.write_text(json.dumps({"kev": [], "epss": {}, "osv": osv}))
        if mode == "status":
            args = ["--status", str(self.dir / "head.json")]
        else:
            args = [str(self.dir / "base.json"), str(self.dir / "head.json"),
                    "--base-closures", str(self.dir / "base-closures")]
        out = io.StringIO()
        with redirect_stdout(out):
            rc = cve_diff.main([*args, "--intel", str(intel), *extra])
        return rc, out.getvalue(), json.loads(found.read_text())

    def tarball(self, pname, version):
        url = f"https://crates.io/api/v1/crates/{pname}/{version}/download"
        return self.store(f"crate-{pname}-{version}.tar.gz.drv", url)

    def test_advisory_without_a_cve_fails_and_links_to_osv(self):
        rc, out, _ = self.scan([("tokio", "1.53.1")], {"tokio 1.53.1": [adv("RUSTSEC-2026-0386")]})
        self.assertEqual(rc, 1)
        self.assertIn("(https://osv.dev/vulnerability/RUSTSEC-2026-0386)", out)

    def test_crate_is_not_judged_build_only(self):
        rc, _, found = self.scan(
            [("tokio", "1.53.1")], {"tokio 1.53.1": [adv("RUSTSEC-2026-0386")]}, runtime=True)
        self.assertEqual(rc, 1)
        self.assertEqual(found["failing"][0]["runtime"], "unknown")

    def test_informational_and_moderate_advisories_are_listed_only(self):
        for kind in ("unsound", "unmaintained", "moderate"):
            rc, out, _ = self.scan([("a", "1.0.0")], {"a 1.0.0": [adv("RUSTSEC-2026-1", kind)]})
            self.assertEqual(rc, 0, kind)
            self.assertIn("RUSTSEC-2026-1", out)
            self.assertIn(kind, out)

    def test_advisory_the_base_had_is_not_new(self):
        rc, _, _ = self.scan(
            [("tokio", "1.53.1")], {"tokio 1.53.1": [adv("RUSTSEC-2026-0386")]},
            base=[("tokio", "1.53.1")])
        self.assertEqual(rc, 0)

    def test_accepted_advisory_stays_out_until_it_expires(self):
        entry = '["tokio-1.53.1"]\ncve = ["RUSTSEC-2026-0386"]\ncomment = "x"\nuntil = "{}"\n'
        osv = {"tokio 1.53.1": [adv("RUSTSEC-2026-0386")]}
        self.assertEqual(self.scan([("tokio", "1.53.1")], osv, whitelist=entry.format("2027-01-30"))[0], 0)
        self.assertEqual(self.scan([("tokio", "1.53.1")], osv, whitelist=entry.format("2026-01-30"))[0], 1)

    def test_status_mode_lists_advisories(self):
        _, _, found = self.scan(
            [("tokio", "1.53.1")], {"tokio 1.53.1": [adv("RUSTSEC-2026-0386")]}, mode="status")
        self.assertEqual([f["cve"] for f in found["open"]], ["RUSTSEC-2026-0386"])
        self.assertTrue(found["open"][0]["crate"])

    def test_unreadable_tarball_derivation_is_reported(self):
        closures = self.dir / "gone"
        closures.mkdir()
        (closures / "h").write_text("/nix/store/00000000000000000000000000000000-crate-gone-1.0.tar.gz.drv")
        (self.dir / "e.json").write_text("[]")
        (self.dir / "i.json").write_text(json.dumps({"kev": [], "epss": {}}))
        out = io.StringIO()
        with redirect_stdout(out):
            cve_diff.main(["--status", str(self.dir / "e.json"), "--intel", str(self.dir / "i.json"),
                           "--head-closures", str(closures), "--json", str(self.dir / "f.json")])
        self.assertIn("advisories not checked for 1 Rust crate", out.getvalue())

    def test_unanswered_crate_is_reported(self):
        _, out, found = self.scan([("tokio", "1.53.1")], {})
        self.assertIn("advisories not checked for 1 Rust crate", out)
        self.assertIn("1 Rust crate", found["osv_error"])


class OsvFetchTest(unittest.TestCase):
    def fetch(self, *answers, crates={("cmov", "0.5.3")}):
        with mock.patch.object(cve_diff, "_post_json", side_effect=list(answers)) as post, \
                mock.patch.object(cve_diff.time, "sleep"), redirect_stdout(io.StringIO()):
            return cve_diff.fetch_osv(crates), post.call_count

    # The batch query names every asked crate as having something listed, so
    # each is then asked for in full.
    listed = {"results": [{"vulns": [{"id": "x"}]}]}

    def test_crates_with_nothing_listed_cost_one_request_together(self):
        crates = {(f"c{i}", "1") for i in range(200)}
        got, calls = self.fetch({"results": [{}] * 200}, crates=crates)
        self.assertEqual(got, {c: [] for c in crates})
        self.assertEqual(calls, 1)

    def test_only_listed_crates_are_asked_for_in_full(self):
        batch = {"results": [{}, {"vulns": [{"id": "GHSA-a"}]}, {"next_page_token": "p2"}]}
        full = {"vulns": [{"id": "GHSA-a", "database_specific": {"severity": "HIGH"}}]}
        got, calls = self.fetch(batch, full, full, crates={("a", "1"), ("b", "1"), ("c", "1")})
        self.assertEqual(got[("a", "1")], [])
        self.assertEqual([a.id for a in got[("b", "1")]], ["GHSA-a"])
        self.assertEqual([a.id for a in got[("c", "1")]], ["GHSA-a"])
        self.assertEqual(calls, 3)

    def test_batches_hold_at_most_1000_crates(self):
        crates = {(f"c{i}", "1") for i in range(1500)}
        got, calls = self.fetch({"results": [{}] * 1000}, {"results": [{}] * 500}, crates=crates)
        self.assertEqual(len(got), 1500)
        self.assertEqual(calls, 2)

    def test_no_batch_is_sent_after_the_deadline(self):
        with mock.patch.object(cve_diff, "OSV_DEADLINE", -1):
            got, calls = self.fetch()
        self.assertEqual(got, {})
        self.assertEqual(calls, 0)

    def test_a_short_batch_answer_is_not_taken_as_nothing_listed(self):
        got, _ = self.fetch(*[{"results": []}] * 3, {"vulns": [{"id": "GHSA-a"}]})
        self.assertEqual([a.id for a in got[("cmov", "0.5.3")]], ["GHSA-a"])

    def test_pages_are_followed_and_aliases_make_one_advisory(self):
        pages = [
            {"vulns": [{"id": "GHSA-a", "aliases": ["CVE-2026-1"],
                        "database_specific": {"severity": "HIGH"}}], "next_page_token": "p2"},
            {"vulns": [{"id": "RUSTSEC-2026-1", "aliases": ["GHSA-a"]},
                       {"id": "RUSTSEC-2026-2", "withdrawn": "2026-01-01T00:00:00Z"},
                       {"id": "RUSTSEC-2026-3",
                        "affected": [{"database_specific": {"informational": "unsound"}}]},
                       {"id": "GHSA-b", "database_specific": {"severity": "LOW"}}]},
        ]
        got, _ = self.fetch(self.listed, *pages)
        self.assertEqual(
            {(a.id, a.kind) for a in got[("cmov", "0.5.3")]},
            {("CVE-2026-1", "vulnerability"), ("RUSTSEC-2026-3", "unsound"), ("GHSA-b", "low")},
        )

    def test_high_severity_outweighs_an_informational_alias(self):
        got, _ = self.fetch(self.listed, {"vulns": [
            {"id": "RUSTSEC-2026-1", "affected": [{"database_specific": {"informational": "unsound"}}]},
            {"id": "GHSA-a", "aliases": ["RUSTSEC-2026-1"], "database_specific": {"severity": "CRITICAL"}},
        ]})
        self.assertEqual([a.kind for a in got[("cmov", "0.5.3")]], ["vulnerability"])

    def test_failed_lookup_has_no_answer(self):
        got, _ = self.fetch(*[OSError("down")] * 6)
        self.assertEqual(got, {})

    def test_an_outage_stops_the_lookups(self):
        crates = {(f"c{i}", "1") for i in range(200)}
        got, calls = self.fetch(*[OSError("down")] * 600, crates=crates)
        self.assertEqual(got, {})
        self.assertLess(calls, 63)


if __name__ == "__main__":
    unittest.main()
