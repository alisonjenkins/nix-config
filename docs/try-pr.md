# Try a PR on this machine before it merges

`just try-pr <number>` builds a nix-config pull request for the machine you
run it on and activates it, without waiting for the merge train. Use it when
a machine is broken and the fix is sitting in a PR, or to prove a change on
real hardware before queueing it. Decision: [ADR 0073](adr/0073-try-a-pr-on-the-host-before-it-merges.md).

```bash
just try-pr 1208              # build, merge onto main, activate until reboot
just try-pr 1208 --switch     # ...and make it the boot default
just try-pr 1208 --build --host home-k8s-master-1   # build only, any host
```

## What it does

1. Reads the PR from GitHub and refuses it unless the owner vouches for it:
   every commit is GitHub-verified and committed by the owner (a web-flow
   "Update branch" commit authored by the owner counts), or the owner's
   latest review approves exactly the current head. Closed, merged and fork
   PRs are refused, and so is a PR that targets a branch other than `main`
   (unless `--as-is`).
2. Fetches the PR head into a dedicated clone
   (`~/git/merge-trains/try/nix-config`, created on first use) and checks the
   fetched commit is the one it vetted, and that every commit the build has
   beyond `main` was in the list it vetted. Your own checkout is never touched.
3. Merges it onto the current `main` in a throwaway worktree, as the merge
   train will, so the machine does not lose what landed on main since the PR
   branched. `--as-is` builds the PR head alone.
4. Builds `nixosConfigurations.<host>.config.system.build.toplevel` with a
   quarter of the CPUs per job and two jobs (`--cores`, `--jobs`), niced, so
   it is safe while ali-desktop is streaming to a headset.
5. Activates it: `--test` (default) runs `switch-to-configuration test`, so a
   reboot reverts; `--switch` and `--boot` also set the system profile.
6. Sets a `host-tested/<host>` commit status on the PR head (success or
   failure), so the PR shows it ran on a real machine. `--build` reports
   `host-built/<host>` instead, since nothing ran. `--no-report` skips it.
   Neither is a required check.

## Getting back to main

- After `--test`: reboot, or `just switch` from an up-to-date main.
- After `--switch` or `--boot`: once the PR lands, `just switch` from main.
  Until then, the previous generation is in the boot menu.
- If `--switch` or `--boot` fails to activate (exit 4), the profile already
  points at the new generation, so it is the boot default. Roll back with
  `sudo nix-env --profile /nix/var/nix/profiles/system --rollback` and
  `sudo /nix/var/nix/profiles/system/bin/switch-to-configuration boot`; the
  script prints both.

## When it refuses

| Message | What to do |
|---|---|
| `these commits are not GitHub-verified commits by the owner` | Re-sign them on a device: `git fetch origin main`, then `git rebase --exec 'git commit --amend --no-edit -S' origin/main` on the PR branch (one commit: `git commit --amend --no-edit -S`), then `git push --force-with-lease`, and run again. Or approve the PR at its head. |
| `targets <branch>; the default build merges onto main` | Retarget the PR to `main`, or `--as-is` to build its head alone. |
| `brings commits GitHub did not list for it` | The head holds commits beyond `main` that the check did not see. With `--as-is` on a PR that targets another branch, that branch's own commits count, so the owner must approve the head. Otherwise run again; if it persists, look at the PR's history. |
| `moved to ... after it was checked` | Someone pushed while it ran. Run again. |
| `does not merge cleanly onto main` | Rebase the PR, or `--as-is` to build its head alone. |
| `activates on this machine (...), not <host>` | Run it on that host, or use `--build`. |

Exit codes: 0 done, 1 refused, 2 usage or a GitHub lookup failed, 3 build
failed (nothing activated), 4 activation failed.

## Code

- `scripts/try-pr/try-pr.sh`; tests `scripts/try-pr/tests/try-pr.bats`
  (`nix build .#checks.x86_64-linux.try-pr-bats`, run by PR check when
  `scripts/try-pr/` changes).
