---
name: strobes
description: >-
  Use when asked about Strobes findings, vulnerabilities or assets: which VMs or
  hosts are affected by a CVE, open criticals on an asset, searching Strobes.
  Queries the tenant with the read-only strobesq CLI.
---

# Strobes

Query with `strobesq`. It is read-only and prints CSV.

| Want | Run |
|---|---|
| Assets affected by a CVE | `strobesq cve CVE-2026-12345` |
| Findings by any filter, grouped by asset | `strobesq query 'severity = 5 and state in (0, 1)'` |
| Assets | `strobesq assets 'id = 12'` |

## Fetch once, then script against the file

Run it once with both outputs, then read the files instead of querying again:

```bash
strobesq cve CVE-2026-12345 --db cve.sqlite > cve.csv
```

- `cve.csv` / table `assets`: one row per asset, with `ip`, `os`, `region`,
  `resource_id`, `account_id`, `states`.
- Table `findings`: `finding_id`, `asset_id`, `severity`, `state`, `title`.
- Work to patch is assets whose `states` contain `new`, `active` or
  `committed`.
- Do not print the whole file into the chat; count and filter with `sqlite3`.

## Query syntax

- Fields: `cve.cve_id`, `cvss`, `severity`, `state`, `title`, `asset.id`,
  `exploit_available` (compare with `"true"`).
- Operators: `=`, `!=`, `>=`, `<=`, `~` (contains), `in (...)`, `and`, `or`.
- `severity`: 1 info, 2 low, 3 medium, 4 high, 5 critical.
- `state`: 0 new, 1 active, 2 resolved, 3 duplicate, 4 n/a, 5 committed,
  6 accepted risk, 7 won't fix.
- Field reference: <https://github.com/strobes-co/ql-documentation>.

## Reading results

- **An empty result is not an all-clear.** Say so when reporting. Strobes only
  holds what its connectors and scanners fed it, and only shows the products
  assigned to you. For an active incident, cross-check another inventory.
- `resolved` in `states` means Strobes believes it is fixed. Report it apart
  from open ones.
- Findings are internal security data. Keep hostnames and IPs out of public
  repos and outside services.

## Login

If it says `not logged in` or HTTP 401, ask the user to run this themselves
and click Authorize:

```bash
strobesq login --url https://<tenant>
```

If the server has no browser login:
`strobesq login --url https://<tenant> --org <org-id> --paste-key`.

Never ask for the key in chat, and never read or print
`~/.config/strobesq/config.json`.
