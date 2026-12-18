---
name: nix-config-workflows
description: How to modify and build this nix-config repo, editing configs, adding hosts, NixOS modules, flake-modules, and secrets. Use when adding a new host / module / flake-module / secret, or when unsure of the test→build→switch→deploy flow, or how to check a change quickly without a full host build. Covers haumea auto-discovery and the git-add-before-build gotcha.
paths:
  - "**/*.nix"
  - "justfile"
---

# nix-config workflows

## Before changing anything
- Run the deployed copy of a script on `PATH` by default. Use the copy from the worktree or branch that holds a change (`scripts/`, `pkgs/`) only when the deployed one is broken and that change fixes it, or when you need to check the new version's behaviour. Say which copy you ran and why.
- Find how the target host installs a package before overriding it: grep `flake-modules/hosts/<hostname>/` and `modules/` as well as `home/`. A home-manager override does nothing when a system module installs it. Put version overrides in a shared overlay (`overlays/`) so both paths get them.
- Before recommending a packaged tool, compare the pinned version with the latest upstream release and check for known bugs. If the pin is stale, use `pkgs.master` or an overlay, and register the pin (`pins` skill).

## Modify configs
1. Edit `modules/`, `home/`, or `flake-modules/hosts/<hostname>/`
   - To check the edit, evaluate before you build. `just check` and
     `nix eval .#nixosConfigurations.<host>.config.system.build.toplevel.drvPath`
     take seconds to a few minutes. `nix build --dry-run` on the toplevel
     lists what would rebuild. Build only the package you changed
     (`nix build .#<pkg>`). In one month 80 full toplevel builds ran, most
     as a check, and none had a `--dry-run` first. Do one when you need the closure
     itself: before `just switch` or a deploy, after a `flake.lock` bump,
     a kernel or boot change, or an overlay change that touches every
     host, or when an eval passed but the build is what failed. Run it in the background.
2. `just test`: temporary activation (reverts on reboot)
3. `just build`: build without activating (error check)
4. `just switch`: activate + permanent
5. Remote hosts: `just deploy .#<hostname>` after local test

## Add new host
1. Create dir `flake-modules/hosts/<hostname>/` (haumea auto-discovers)
2. `default.nix`: flake-parts module defining `flake.nixosConfigurations.<hostname>` (or `darwinConfigurations`/`homeConfigurations`)
3. `hardware-configuration.nix` wrapped: `{ ... }: { flake.nixosModules.<hostname>-hardware = { ... }; }`
4. `disko-config.nix` wrapped: `{ ... }: { flake.nixosModules.<hostname>-disko-config = { ... }; }`
5. Reference: custom modules `self.nixosModules.*`, home `self.homeModules.*`, secrets `self + "/secrets/..."`, overlays `self.overlays.*`
6. `git add` new files before `nix eval`/`nix build` sees them (flake git tracking)

## Add new NixOS module (2-step)
1. Create `modules/<name>/default.nix` (options pattern: `options.*` / `config = mkIf cfg.enable`)
2. Export in `flake-modules/nixos-modules.nix` (add to `flake.nixosModules`)
3. Reference in hosts via `self.nixosModules.<name>`, enable `modules.<name>.enable = true`
4. `git add` new `modules/` files before build

## Add new flake-module
1. Create `.nix` in `flake-modules/` or `flake-modules/hosts/`
2. Auto-discovered by haumea, no `flake.nix` edit needed
3. Signature: `{ inputs, self, ... }: { flake = { ... }; }`

## Add secrets
1. Add age keys to `.sops.yaml` if needed
2. Create in `secrets/` or `secrets/<hostname>/`
3. Naming: unencrypted `<name>.dec.yaml` (gitignored); encrypted `<name>.enc.yaml`
4. Encrypt with `sops`
5. Reference via `sops.secrets.<name>`
