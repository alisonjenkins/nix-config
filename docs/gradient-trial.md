# Gradient trial

A side-by-side trial of [Gradient](https://github.com/wavelens/gradient) next to GitHub Actions, run by `modules.gradientTrial` (`modules/gradient-trial`).

It uses the nixpkgs `services.gradient` module and packages (2.1.2 at the time of writing). Nothing reports back to GitHub: no webhooks, GitHub App or automatic triggers.

## Where it runs

Server and worker run on `home-k8s-master-1`. The database is `gradient` on the existing CloudNativePG cluster `kagent-db`.

- It is the host that runs the CI runners, so both systems get the same hardware.
- The NAR cache and worker state live in `/var/lib/nix-builds/gradient`, on the build disk rather than `/`.

Risks on this host:

- The k3s control plane and Jellyfin run here too. Builds have already stalled the media server's PostgreSQL through disk contention.
- Builds run in `nix-daemon`, not in the Gradient units. They get the daemon's limits, shared with CI. The units' lower CPU and IO weights cover only the server and evaluation. The protection is running by hand and never alongside CI.
- Evaluation is capped at 32 GiB.
- All VM disks are on one NVMe.
- The NAR cache is capped at 150 GB on the disk CI uses for build scratch.
- The `gradient-worker` user is added to `nix.settings.trusted-users`, which is root-equivalent. Evaluations are started by hand.

## Database

`home-cluster` (`kagent-postgres/`) holds the role, the `Database`, the `pg_hba` rules, the resources and the Service. Merge that first.

`kagent-db` is the only CloudNativePG cluster on PostgreSQL 18, and Gradient refuses to start below 18. Every other cluster would need a major upgrade.

Path from the host:

- The Service `kagent-db-host` has the fixed ClusterIP `10.43.53.20`. Nothing new is reachable from outside the cluster network. The address had no DNS record on 2026-12-30, so it looked unused.
- `/etc/hosts` maps `kagent-db-rw.kagent.svc.cluster.local` to it, a name in the server certificate.
- The connection uses `sslmode=verify-full`. `gradient-db-ca.service` copies `ca.crt` from the `kagent-db-ca` Secret hourly, because CloudNativePG rotates its CA.

Isolation is by `pg_hba`:

- The `gradient` role reaches only the `gradient` database, only over TLS.
- Other roles cannot reach the `gradient` database over the network.

The role's password is in two SOPS files, one per repo: `gradient/database_password` here and `gradient-db-credentials.enc.yaml` there. Change both together.

### Capacity

| Setting | Before | After |
|---|---|---|
| Memory request / limit | 256Mi / 512Mi | 1Gi / 3Gi |
| CPU request | 50m | 500m |
| `max_connections` | 50 | 120 |
| `shared_buffers` | 64MB | 512MB |
| `max_locks_per_transaction` | 64 (default) | 1024 |

- `max_connections` covers Gradient's default pools (58) plus `kagent`.
- `max_locks_per_transaction` copies the nixpkgs module.
- Memory and CPU are estimates. Nothing has been measured; watch usage during the first runs.

Merging the change restarts `kagent-db`, so `kagent` loses its database briefly.

### Disk contention

More CPU or memory does not help disk contention.

- The `kagent-db` pod runs on `home-k8s-master-1` (checked 2026-12-30). Nothing pins it there.
- The volume is `local-path`: `/var/lib/rancher`, on the root disk (`vda`), shared with k3s. It had 77 GB free.
- The node had about 117 GiB of memory available, so the new request and limit fit.
- The build disk (`vdb`) and `/nix` (`vdc`) are separate virtual disks, but all three are on one physical NVMe.
- Gradient's database writes therefore compete with its own builds, and could slow `kagent`.

## Using it

Deploy the host, then tunnel to the loopback port:

```bash
ssh -L 8180:127.0.0.1:8180 home-k8s-master-1
```

Open <http://localhost:8180> and log in as `admin`. The password:

```bash
sops -d --extract '["gradient"]["admin_password"]' secrets/home-k8s-master-1/gradient.yaml
```

Open project `nix-config`, task `ali-desktop`, and press **Run**. It builds the latest commit of the default branch.

## Comparing timings

Both systems share one `/nix/store`, and CI pushes to `cache.nixcache.org`, which Gradient substitutes from. Whichever builds a commit second gets it almost free.

`build-and-cache.yaml` builds only the nightly `flake.lock` push to `main` (and manual runs). So give each night's lock update to one system, and alternate.

A CI night needs no action.

A Gradient night:

1. Before the lock PR merges, stop CI from building it:

   ```bash
   gh workflow disable build-and-cache.yaml
   ```

2. After the merge, check that no other build is running on the host. Then press **Run**.
3. When it finishes, turn CI back on and fill the cache. Do not count this run:

   ```bash
   gh workflow enable build-and-cache.yaml
   ```

   ```bash
   gh workflow run build-and-cache.yaml -f force_push=true
   ```

Disabling the workflow also skips its other jobs for that night.

What to record:

| | CI | Gradient |
|---|---|---|
| Evaluation and build | `build-desktops`: `nix-fast-build (push) exited ... after Ns`; per host in the result JSON below it | Evaluation page |

Runs from before the switch to `nix-fast-build` have other markers: evaluation
from the dry-run step to `ali-desktop needs building`, build from
`=== Building ali-desktop ===` to `=== ali-desktop complete ===`.

- Also record the commit, derivations built and paths fetched. Compare runs of similar size.
- Do not mix CI runs from before and after the switch in one baseline.
- Collect at least five runs of each.

Gradient runs up to 6 builds at once with 8 cores each. CI builds two hosts at
once, each with `max-jobs` 3, on this host.

## Removing it

1. In `flake-modules/hosts/home-k8s-master-1/default.nix`, remove the `self.nixosModules.gradient-trial` import and the `modules.gradientTrial` block.
2. Delete `modules/gradient-trial`, its line in `flake-modules/nixos-modules.nix`, `secrets/home-k8s-master-1/gradient.yaml` and this file.
3. Deploy.
4. On the host, delete `/var/lib/nix-builds/gradient`, `/nix/var/nix/gcroots/gradient`, `/var/lib/gradient` and `/var/lib/gradient-worker`. The next GC then frees the store paths.
5. In `home-cluster`, delete the `Database` resource (this drops the database) and set the role to `ensure: absent`. Merge and let Flux apply it.
6. Then remove the role entry, its Secret, the `pg_hba` rules and the `kagent-db-host` Service, and restore the old capacity settings.

Removing the role entry without step 5 leaves the role in PostgreSQL.

## Open questions

- Is `kagent` happy to share its instance, including the restart on merge?
- Is `ali-desktop` alone enough, or should all four desktop hosts be tasks?
- Not yet tested on the host: state provisioning, evaluation of this flake under Gradient, and builds that need system features. The database path was tested with a local PostgreSQL 18 using the same `pg_hba` rules.
