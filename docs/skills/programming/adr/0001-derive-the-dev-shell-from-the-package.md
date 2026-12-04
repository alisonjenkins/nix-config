# 0001. Derive the dev shell from the package, not a second input list

- Status: Accepted
- Date: 2026-12-04

## Context

A common flake layout builds the project as `packages.default` and then
declares `devShells.default = pkgs.mkShell { ... }` listing the same
compiler and libraries again. The two lists are written in different forms
(`buildInputs` on the package, `packages` or `buildInputs` on the shell) and
drift: a library added to the package is missing in the shell, or the shell
pins a tool the build no longer uses.

Vimjoyer's "NIXBITS: Don't Use mkShell In Nix"
(https://www.youtube.com/watch?v=Smrusg1k2Nk, watched 2026-12-04) makes the
case:

- `mkShell` is a thin wrapper over `stdenv.mkDerivation`, so a package
  derivation is already usable as a shell.
- `nix develop` with no `devShells.<system>.default` falls back to
  `packages.<system>.default`, so a package-only flake already has a shell.
- Dev-only tools (language server, debugger) can be added with
  `overrideAttrs` on the package.

The `programming` skill's Nix rules already say a value used twice gets one
definition. They said nothing about dev shells, so agents wrote the
duplicate shell by default.

## Decision

`home/skills/programming/languages/nix.md` gains a rule:

1. When a package exists, the dev shell is derived from it, never from a
   second hand-kept input list.
2. Dev-only tools go on a derived copy exposed as `devShells.default`
   (`pkg.overrideAttrs` appending to `nativeBuildInputs`), so the shipped
   package does not change.
3. `pkgs.mkShell { inputsFrom = [ pkg ]; packages = [ ... ]; }` is an
   equal choice. It is the nixpkgs-standard way to say the same thing.
4. A plain `mkShell` with its own list stays correct when there is no
   package to derive from (a tools-only shell).

A behaviour eval, `home/skill-evals/programming/dev-shell-from-package`,
checks that a reply adding a shell beside an existing package does not
copy the package's inputs.

## Alternatives rejected

- **Delete `devShells` and rely on the fallback alone.** The video's
  minimal form. It gives no place for dev-only tools, and adding them to
  the package itself would ship a language server in its build inputs.
- **Only `overrideAttrs`, no `inputsFrom`.** `inputsFrom` is the documented
  nixpkgs idiom, works across several packages at once, and keeps
  `mkShell`'s defaults. Both satisfy the rule; banning one adds nothing.
- **Put the rule in the `nix` family skill.** That skill covers Nix repo
  workflows that are not writing Nix (decision nix/0001). Writing a
  `devShells` output is writing Nix, which `programming` owns.

## Consequences

- Shells built this way also run the package's `shellHook` and setup
  hooks, which is the point: the shell matches the build.
- Repos with an existing duplicate shell are not rewritten as a side
  effect; the rule applies when an agent writes or edits the shell.
