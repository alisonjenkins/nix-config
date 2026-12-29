import contextlib
import io
import json
import os
import sqlite3
import tempfile
import threading
import unittest
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

import strobesq

KEY = "test-master-key"


def bug(bug_id, asset_id, name, severity=5, state=0):
    return {
        "id": str(bug_id),
        "title": f"finding {bug_id}",
        "severity": severity,
        "state": state,
        "asset": {"id": str(asset_id), "name": name, "hostname": name, "ipaddress": "10.0.0.1", "os": "Windows",
                  "region": "eu-west-2", "resourceId": f"i-{asset_id}", "accountId": "acc", "cloudType": 1},
    }


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *args):
        pass

    def reply(self, status, body, headers=()):
        self.send_response(status)
        for header in headers:
            self.send_header(*header)
        self.end_headers()
        self.wfile.write(json.dumps(body).encode())

    def do_POST(self):
        payload = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        self.server.seen.append((self.path, self.headers.get("Authorization"), payload))
        status, body, headers = self.server.script.pop(0)
        self.reply(status, body, headers)


def page(objects, has_next=False, cursor=None):
    return (200, {"data": {"allBugs": {"hasNext": has_next, "lastCursor": cursor, "objects": objects}}}, ())


class CliTest(unittest.TestCase):
    def setUp(self):
        self.server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
        self.server.seen, self.server.script = [], []
        threading.Thread(target=self.server.serve_forever, daemon=True).start()
        self.addCleanup(self.server.server_close)
        self.addCleanup(self.server.shutdown)
        tmp = tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        self.config = Path(tmp.name) / "strobesq" / "config.json"
        os.environ["STROBESQ_CONFIG"] = str(self.config)
        self.addCleanup(os.environ.pop, "STROBESQ_CONFIG")
        strobesq.RETRY_BASE_SECONDS = 0
        self.url = f"http://127.0.0.1:{self.server.server_port}"

    def configure(self):
        strobesq.save_config({"url": self.url, "org_id": "org-1", "key": KEY})

    def run_cli(self, *argv):
        out, err = io.StringIO(), io.StringIO()
        with contextlib.redirect_stdout(out), contextlib.redirect_stderr(err):
            code = strobesq.main(list(argv))
        return code, out.getvalue(), err.getvalue()

    def test_cve_groups_findings_by_asset_across_pages(self):
        self.configure()
        self.server.script = [
            page([bug(1, 7, "web01", state=2)], has_next=True, cursor="c1"),
            page([bug(2, 7, "web01"), bug(3, 8, "web02")]),
        ]
        code, out, _ = self.run_cli("cve", "cve-2026-12345")
        self.assertEqual(code, 0)
        self.assertEqual(
            out.splitlines(),
            [
                "asset_id,asset,hostname,ip,os,region,resource_id,account_id,severity,states,finding_ids",
                "7,web01,web01,10.0.0.1,Windows,eu-west-2,i-7,acc,critical,new resolved,1 2",
                "8,web02,web02,10.0.0.1,Windows,eu-west-2,i-8,acc,critical,new,3",
            ],
        )
        path, auth, payload = self.server.seen[1]
        self.assertEqual((path, auth), ("/api/public/graphql/", f"token {KEY}"))
        self.assertEqual(payload["variables"]["q"], 'cve.cve_id = "CVE-2026-12345"')
        self.assertEqual(payload["variables"]["after"], "c1")

    def test_db_export_holds_assets_and_findings_for_scripts(self):
        self.configure()
        self.server.script = [page([bug(1, 7, "web01", state=2), bug(2, 7, "web01"), bug(2, 7, "web01")])]
        db = self.config.parent / "out.sqlite"
        code, _, err = self.run_cli("cve", "CVE-2026-12345", "--db", str(db))
        self.assertEqual(code, 0, err)
        with contextlib.closing(sqlite3.connect(db)) as con:
            assets = con.execute("select asset_id, resource_id, severity, states from assets").fetchall()
            findings = con.execute("select finding_id, asset_id, state from findings order by 1").fetchall()
        self.assertEqual(assets, [("7", "i-7", "critical", "new resolved")])
        self.assertEqual(findings, [("1", "7", "resolved"), ("2", "7", "new")])
        self.assertEqual(db.stat().st_mode & 0o777, 0o600)

    def test_failed_query_leaves_the_previous_export_alone(self):
        self.configure()
        db = self.config.parent / "out.sqlite"
        db.write_text("previous")
        self.server.script = [page([bug(1, 7, "a")], has_next=True, cursor="c1"), (401, {}, ())]
        code, _, _ = self.run_cli("cve", "CVE-2026-12345", "--db", str(db))
        self.assertEqual((code, db.read_text()), (1, "previous"))

    def test_server_that_repeats_a_page_fails_instead_of_looping(self):
        self.configure()
        self.server.script = [page([bug(1, 7, "a")], has_next=True, cursor=c) for c in ("c1", "c2")]
        code, out, err = self.run_cli("cve", "CVE-2026-12345")
        self.assertEqual((code, out, len(self.server.seen)), (1, "", 2))
        self.assertIn("same results", err)

    def test_empty_result_warns_that_it_is_not_proof(self):
        self.configure()
        self.server.script = [page([])]
        code, _, err = self.run_cli("cve", "CVE-2026-12345")
        self.assertEqual(code, 0)
        self.assertIn("does not prove", err)

    def test_graphql_error_fails_without_printing_partial_data(self):
        self.configure()
        body = {"errors": [{"message": "bad field"}], "data": {"allBugs": {"hasNext": False, "objects": [bug(1, 7, "a")]}}}
        self.server.script = [(200, body, ())]
        code, out, err = self.run_cli("query", "nope = 1")
        self.assertEqual((code, out), (1, ""))
        self.assertIn("bad field", err)

    def test_redirect_is_refused(self):
        self.configure()
        self.server.script = [(302, {}, [("Location", f"{self.url}/elsewhere")])]
        code, _, err = self.run_cli("cve", "CVE-2026-12345")
        self.assertEqual(code, 1)
        self.assertEqual(len(self.server.seen), 1)
        self.assertNotIn(KEY, err)

    def test_server_error_is_retried(self):
        self.configure()
        self.server.script = [(502, {}, ()), page([])]
        code, _, _ = self.run_cli("cve", "CVE-2026-12345")
        self.assertEqual((code, len(self.server.seen)), (0, 2))

    def test_device_login_stores_key_privately_and_never_prints_it(self):
        self.server.script = [
            (200, {"device_code": "d", "user_code": "AB-12", "interval": 0, "expires_in": 60}, ()),
            (400, {"error": "authorization_pending"}, ()),
            (200, {"organization_id": "org-9", "master_key": KEY}, ()),
        ]
        code, out, err = self.run_cli("login", "--url", self.url, "--no-browser")
        self.assertEqual(code, 0, err)
        self.assertIn("AB-12", out)
        self.assertNotIn(KEY, out + err)
        self.assertEqual(json.loads(self.config.read_text()), {"url": self.url, "org_id": "org-9", "key": KEY})
        self.assertEqual(self.config.stat().st_mode & 0o777, 0o600)

    def test_plain_http_to_a_remote_host_is_rejected(self):
        code, _, err = self.run_cli("login", "--url", "http://example.com", "--no-browser")
        self.assertEqual(code, 1)
        self.assertIn("https", err)

    def test_malformed_cve_is_rejected_before_any_request(self):
        self.configure()
        code, _, _ = self.run_cli("cve", 'CVE-1" or id > 0')
        self.assertEqual((code, self.server.seen), (1, []))


if __name__ == "__main__":
    unittest.main()
