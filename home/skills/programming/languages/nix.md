# Nix

## Repo shape
Flake layout varies between repos; check what's there before assuming a
convention. Common patterns:
- **Dendritic** (flake-parts + haumea, or similar): files under a modules
  directory are auto-discovered; adding a file is enough, no central import
  list. If the repo uses this, follow it; don't hand-roll an import list.
- **Explicit imports**: a central `default.nix`/`flake.nix` lists every
  module by path. Adding a file *does* require updating the list.
- Modules commonly follow the options pattern: `options.<name>` plus
  `config = lib.mkIf cfg.enable { ... }`; confirm the repo uses it before
  assuming.
- If the repo favors flake-output cross-references (`self.nixosModules.*`,
  `self + "/path"`) over relative imports (`../../`), match that; grep for the
  existing style rather than picking one.

## Rules
- **DRY is enforced.** A value used twice (SSH keys, hostnames, ports, mandate
  text) gets one definition and is referenced. Duplicated literals are a bug.
  Before writing any literal (SSH key, IP, DNS name, hostname, git URL,
  password hash) grep the flake for it. If it exists, extract the existing
  occurrence into a shared file or a `flake.lib.<topic>` output and consume it
  from both places. Do not add the second copy.
- **Machine-specific settings go in the host's own configuration**, never in a
  shared module. `modules/base` and friends apply to desktops, laptops and
  servers alike; a core-count limit, kernel parameter, or hardware workaround
  that suits one machine is wrong for the others. Ask which hosts a setting
  applies to before putting it somewhere shared.
- New or renamed files must be `git add`ed before building; see the
  `testing` skill's `languages/nix.md` for why and the fuller build ladder.
- `symlinkJoin` merges directory *contents*. To keep each input as its own
  named directory, use `linkFarm`. Mixing these up silently flattens trees.
- **A lambda default on a module argument does not make it optional.**
  `{ someArg ? "fallback", ... }:` looks safe to omit, and is not: the module
  system resolves named arguments through `_module.args` and never consults
  the default, failing with `error: attribute 'someArg' missing`. Every
  configuration importing the module must pass the value, so a genuinely
  optional argument should be read as `args.someArg or "fallback"` from an
  `@ args` pattern instead. This bites when a module is shared between
  configurations with different argument sets, such as a NixOS host and a
  standalone home-manager configuration.
- Store paths are often relative symlinks (`share/<pkg>/skills -> ../../lib/...`). `cp -r` copies
  the dangling link; use `cp -rL --no-preserve=mode` to build a modified copy in `runCommand`.
- Function application binds tighter than `+`: `pkgs.writeText "n" ''a'' + b` adds to the
  derivation, not the text. Parenthesise the text argument.
- A multi-line value spliced into a `''` block keeps its own line breaks but not the block's
  indentation. Pre-indent it when the target is YAML.
- **Do not feed a package from one nixpkgs set into a consumer from another.**
  A dependency built from `pkgs.unstable` links against unstable's glibc; a
  consumer in `pkgs` (a release branch) cannot resolve those versioned symbols
  and fails at link time with `undefined reference ... @GLIBC_2.44`. Take the
  dependency from the consumer's own set, or take the consumer from the same set.
- `pkg.override { dep = x; }` only reaches arguments the package's own function
  declares. A name resolved inside a `buildFHSEnv` `targetPkgs`/`multiPkgs`
  callback comes from that callback's `pkgs`, so an override argument never
  arrives. Check the package's `package.nix` before promising an override.
- **Derive the dev shell from the package; never keep a second input list.**
  When the flake already builds the project, a `mkShell` that repeats its
  `buildInputs`/`nativeBuildInputs` is the DRY rule broken: the two drift and
  the shell stops matching the build. A package already works as a shell
  (`mkShell` is a thin wrapper over `mkDerivation`), and `nix develop` with no
  `devShells.<system>.default` falls back to `packages.<system>.default`.
  Add dev-only tools on a derived copy, kept out of `packages`:
  `devShells.default = pkg.overrideAttrs (old: { nativeBuildInputs = (old.nativeBuildInputs or [ ]) ++ [ pkgs.rust-analyzer ]; });`
  or, where `mkShell`'s own attributes are wanted,
  `pkgs.mkShell { inputsFrom = [ pkg ]; packages = [ pkgs.rust-analyzer ]; }`.
  A plain `mkShell` with its own list is right only when no package exists
  (a tools-only shell) (decision programming/0001).
- Avoid IFD. Prefer `source`-linked store paths over `builtins.readFile` into
  a text option when the thing is a whole directory.
- Overlays here take only `{ inputs }` and branch on
  `final.stdenv.hostPlatform.system`.

## Build loop
See the `testing` skill's `languages/nix.md` for the eval/build/activation/VM
ladder, and the `infra` skill's `nix.md` for deploy commands; check for a
project-local workflow skill for host/module/secret scaffolding conventions.

## Inputs

Bumping, adding or pinning a flake or tack input is the `nix` skill's
job (`inputs.md`). Run its `detect-inputs.sh` before touching `flake.lock`
or `.tack/`.
