"""Read-only query CLI for a Strobes tenant. Sends GraphQL queries only."""

import argparse
import csv
import getpass
import json
import os
import re
import sqlite3
import sys
import time
import urllib.error
import urllib.parse
import urllib.request
import webbrowser
from contextlib import closing
from pathlib import Path

# The server returns at most this many per page.
PAGE_SIZE = 200
# 100k results is past any useful answer.
MAX_PAGES = 500
PROGRESS_EVERY_PAGES = 10
TIMEOUT_SECONDS = 60
ATTEMPTS = 3
RETRY_BASE_SECONDS = 1.0

SEVERITIES = {1: "info", 2: "low", 3: "medium", 4: "high", 5: "critical"}
STATES = {0: "new", 1: "active", 2: "resolved", 3: "duplicate", 4: "n/a", 5: "committed", 6: "accepted-risk", 7: "wont-fix"}

FINDINGS_QUERY = """
query Findings($org: UUID, $q: String, $after: String, $size: Int) {
  allBugs(organizationId: $org, searchQuery: $q, after: $after, pageSize: $size) {
    hasNext
    lastCursor
    objects { id title severity state asset { id name hostname ipaddress os region resourceId accountId } }
  }
}
"""

ASSETS_QUERY = """
query Assets($org: UUID, $q: String, $after: String, $size: Int) {
  allAssets(organizationId: $org, searchQuery: $q, after: $after, pageSize: $size) {
    hasNext
    lastCursor
    objects { id name hostname ipaddress os region resourceId }
  }
}
"""

EMPTY_WARNING = (
    "strobesq: no matches. This does not prove nothing is affected: "
    "Strobes data may be stale and you only see products assigned to you."
)


ASSET_COLUMNS = ["asset_id", "asset", "hostname", "ip", "os", "region", "resource_id", "account_id", "severity", "states", "finding_ids"]
FINDING_COLUMNS = ["finding_id", "asset_id", "severity", "state", "title"]


class CliError(Exception):
    pass


class NoRedirect(urllib.request.HTTPRedirectHandler):
    # A followed redirect would carry the key to another host.
    def redirect_request(self, *args, **kwargs):
        return None


OPENER = urllib.request.build_opener(NoRedirect)


def config_path():
    override = os.environ.get("STROBESQ_CONFIG")
    base = os.environ.get("XDG_CONFIG_HOME") or Path.home() / ".config"
    return Path(override) if override else Path(base) / "strobesq" / "config.json"


def save_config(config):
    path = config_path()
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    temporary = path.with_suffix(".tmp")
    temporary.unlink(missing_ok=True)
    with os.fdopen(os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "w") as handle:
        json.dump(config, handle)
    temporary.replace(path)


def load_config():
    try:
        return json.loads(config_path().read_text())
    except FileNotFoundError:
        raise CliError("not logged in; run: strobesq login --url https://<tenant>") from None


def check_url(url):
    parts = urllib.parse.urlsplit(url)
    local = parts.hostname in ("127.0.0.1", "localhost", "::1")
    if parts.scheme != "https" and not (parts.scheme == "http" and local):
        raise CliError(f"refusing non-https URL: {url}")
    return url.rstrip("/")


def api_root(url):
    return url if url.endswith("/api") else f"{url}/api"


def post(url, body, key=None):
    """Return (status, decoded JSON). Retries 5xx and network failures."""
    headers = {"Content-Type": "application/json", "Accept": "application/json"}
    if key:
        headers["Authorization"] = f"token {key}"
    request = urllib.request.Request(url, json.dumps(body).encode(), headers)
    for attempt in range(1, ATTEMPTS + 1):
        try:
            with OPENER.open(request, timeout=TIMEOUT_SECONDS) as response:
                status, raw = response.status, response.read()
        except urllib.error.HTTPError as error:
            status, raw = error.code, error.read()
        except (urllib.error.URLError, TimeoutError) as error:
            if attempt == ATTEMPTS:
                raise CliError(f"cannot reach {url}: {error}") from None
            status, raw = None, b""
        if status is not None and (status < 500 or attempt == ATTEMPTS):
            break
        time.sleep(RETRY_BASE_SECONDS * attempt)
    try:
        return status, json.loads(raw)
    except ValueError:
        if status < 300:
            raise CliError(f"{url} returned HTTP {status} without JSON") from None
        return status, {}


def fetch_all(config, query, field, search):
    url = f"{api_root(check_url(config['url']))}/public/graphql/"
    # The API ignores `page`, so only the cursor moves through the results.
    rows, seen, cursor = [], set(), None
    for number in range(1, MAX_PAGES + 1):
        variables = {"org": config["org_id"], "q": search, "after": cursor, "size": PAGE_SIZE}
        status, body = post(url, {"query": query, "variables": variables}, config["key"])
        if status == 401:
            raise CliError("HTTP 401: key invalid or revoked; run login again")
        if status == 403:
            raise CliError("HTTP 403: your role or an IP allowlist blocks API access")
        if body.get("errors"):
            raise CliError("; ".join(str(error.get("message", error)) for error in body["errors"]))
        if status >= 300:
            raise CliError(f"{url} returned HTTP {status}")
        result = (body.get("data") or {}).get(field)
        if result is None:
            raise CliError(f"response has no {field} data")
        fresh = list({row["id"]: row for row in result["objects"] if row["id"] not in seen}.values())
        seen.update(row["id"] for row in fresh)
        rows.extend(fresh)
        if number % PROGRESS_EVERY_PAGES == 0:
            print(f"strobesq: {len(rows)} results so far", file=sys.stderr, flush=True)
        if not result["hasNext"]:
            return rows
        cursor = result.get("lastCursor")
        if not fresh or not cursor:
            raise CliError("the server returned the same results again; stopping with nothing written")
    raise CliError(f"more than {MAX_PAGES * PAGE_SIZE} results; narrow the query")


def group_by_asset(findings):
    groups = {}
    for finding in findings:
        asset = finding.get("asset") or {}
        groups.setdefault(asset.get("id"), (asset, []))[1].append(finding)
    rows = []
    for asset, found in groups.values():
        worst = max(finding.get("severity") or 0 for finding in found)
        states = sorted({finding.get("state") for finding in found}, key=str)
        rows.append(
            [
                asset.get("id"),
                asset.get("name"),
                asset.get("hostname"),
                asset.get("ipaddress"),
                asset.get("os"),
                asset.get("region"),
                asset.get("resourceId"),
                asset.get("accountId"),
                SEVERITIES.get(worst, worst),
                " ".join(str(STATES.get(state, state)) for state in states),
                " ".join(finding["id"] for finding in found),
            ]
        )
    return sorted(rows, key=lambda row: str(row[1]))


def write_csv(header, rows):
    writer = csv.writer(sys.stdout, lineterminator="\n")
    writer.writerow(header)
    writer.writerows(rows)


def finding_rows(findings):
    return [
        [
            finding["id"],
            (finding.get("asset") or {}).get("id"),
            SEVERITIES.get(finding.get("severity"), finding.get("severity")),
            STATES.get(finding.get("state"), finding.get("state")),
            finding.get("title"),
        ]
        for finding in findings
    ]


def write_db(path, tables):
    """Replace path with a new database, so a reader never sees half an export."""
    path.parent.mkdir(parents=True, exist_ok=True)
    temporary = path.with_name(path.name + ".tmp")
    temporary.unlink(missing_ok=True)
    # Hostnames and IPs of vulnerable machines: owner only.
    os.close(os.open(temporary, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600))
    with closing(sqlite3.connect(temporary)) as connection, connection:
        for name, columns, rows in tables:
            connection.execute(f"CREATE TABLE {name} ({', '.join(columns)})")
            connection.executemany(f"INSERT INTO {name} VALUES ({', '.join('?' * len(columns))})", rows)
    temporary.replace(path)


def show_findings(search, db):
    findings = fetch_all(load_config(), FINDINGS_QUERY, "allBugs", search)
    rows = group_by_asset(findings)
    if db:
        write_db(db, [("assets", ASSET_COLUMNS, rows), ("findings", FINDING_COLUMNS, finding_rows(findings))])
    write_csv(ASSET_COLUMNS, rows)
    print(f"strobesq: {len(findings)} findings on {len(rows)} assets", file=sys.stderr)
    if not findings:
        print(EMPTY_WARNING, file=sys.stderr)


def cmd_cve(args):
    cve = args.cve_id.upper()
    if not re.fullmatch(r"CVE-\d{4}-\d{4,}", cve):
        raise CliError(f"not a CVE ID: {args.cve_id}")
    show_findings(f'cve.cve_id = "{cve}"', args.db)


def cmd_query(args):
    show_findings(args.search, args.db)


def cmd_assets(args):
    assets = fetch_all(load_config(), ASSETS_QUERY, "allAssets", args.search)
    columns = ["id", "name", "hostname", "ipaddress", "os", "region", "resourceId"]
    write_csv(columns, [[asset.get(column) for column in columns] for asset in assets])
    print(f"strobesq: {len(assets)} assets", file=sys.stderr)


def device_login(url, open_browser):
    status, start = post(f"{api_root(url)}/v1/cli/auth/device/", {"client_name": "strobesq"})
    if status == 404:
        raise CliError("this server has no browser login; use: login --url ... --org <org-id> --paste-key")
    if status >= 300:
        raise CliError(f"login start returned HTTP {status}")
    code = urllib.parse.quote(start["user_code"])
    page = url.removesuffix("/api") + "/" + (start.get("verification_path") or f"cli/login?code={code}").lstrip("/")
    print(f"Open {page}\nCheck it shows code {start['user_code']}, then click Authorize.", flush=True)
    if open_browser:
        webbrowser.open(page)
    interval = start.get("interval", 5)
    deadline = time.monotonic() + start.get("expires_in", 600)
    while time.monotonic() < deadline:
        time.sleep(interval)
        status, body = post(f"{api_root(url)}/v1/cli/auth/device/token/", {"device_code": start["device_code"]})
        if status < 300:
            return {
                "url": check_url(body.get("api_base_url") or url),
                "org_id": body["organization_id"],
                "key": body["master_key"],
            }
        error = body.get("error")
        if error == "slow_down":
            interval += 5
        elif error != "authorization_pending":
            raise CliError(f"login failed: {error or f'HTTP {status}'}")
    raise CliError("login code expired")


def cmd_login(args):
    url = check_url(args.url)
    if args.paste_key:
        if not args.org:
            raise CliError("--paste-key needs --org")
        config = {"url": url, "org_id": args.org, "key": getpass.getpass("API key: ").strip()}
    else:
        config = device_login(url, not args.no_browser)
    save_config(config)
    print(f"Saved to {config_path()}")


def parse_args(argv):
    parser = argparse.ArgumentParser(prog="strobesq", description=__doc__)
    commands = parser.add_subparsers(required=True)
    login = commands.add_parser("login", help="authorise in the browser and store the key")
    login.add_argument("--url", required=True)
    login.add_argument("--no-browser", action="store_true")
    login.add_argument("--paste-key", action="store_true", help="type an API key instead")
    login.add_argument("--org", help="organization ID, with --paste-key")
    login.set_defaults(run=cmd_login)
    cve = commands.add_parser("cve", help="assets with findings for a CVE")
    cve.add_argument("cve_id")
    cve.set_defaults(run=cmd_cve)
    query = commands.add_parser("query", help="findings matching a Strobes query, by asset")
    query.add_argument("search")
    query.set_defaults(run=cmd_query)
    for command in (cve, query):
        command.add_argument("--db", type=Path, help="also save assets and findings tables to this SQLite file")
    assets = commands.add_parser("assets", help="assets matching a Strobes query")
    assets.add_argument("search")
    assets.set_defaults(run=cmd_assets)
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(argv)
    try:
        args.run(args)
    except CliError as error:
        print(f"strobesq: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
