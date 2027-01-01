# Nix

Find out which part is slow. The fixes have nothing in common.

| Slow part | Sign |
|---|---|
| Evaluation | `nix eval` or `--dry-run` is slow before anything builds |
| Downloading | Many "copying path" lines |
| Building | One derivation runs for minutes |
| Closure size | Big images, slow deploys |

## Profiling

| Question | Command |
|---|---|
| Evaluation time | `time nix eval --no-eval-cache --raw .#x.drvPath` |
| Which function | `nix eval --no-eval-cache --eval-profiler flamegraph --raw .#x.drvPath`, which writes `nix.profile`. Open it in speedscope or `flamegraph.pl` |
| Counts of thunks, calls, memory | `NIX_SHOW_STATS=1 nix eval --no-eval-cache …` |
| What will build | `nix build --dry-run` |
| Which build is slow | `nix build -L … \|& nom` (nix-output-monitor) |
| What makes it big | `nix path-info -rSh ./result \| sort -hk2 \| tail`, or `nix-tree ./result` |
| Why a path is in it | `nix why-depends ./result /nix/store/…` |
| What changed | `nix store diff-closures ./old ./new` |

Traps:

- **The eval cache.** A second run of a clean flake takes almost no time. Pass
  `--no-eval-cache`.
- **A warm store.** A build that is already there takes no time. To time one
  derivation again, use `nix build --rebuild`.
- **Evaluation alone** is what `.drvPath` gives you. Asking for the output
  also builds it.

## Evaluation

1. **Import nixpkgs once.** Each `import nixpkgs { … }` costs seconds and
   hundreds of MB. Pass one `pkgs` down. Use `legacyPackages` when you need no
   config or overlays.
2. **Cut duplicate inputs** with `follows`.
3. **No import from derivation.** Evaluation stops to build something. Find it
   with `--option allow-import-from-derivation false`, then commit the
   generated file.
4. **Evaluate only what is needed.** Build one attribute, not
   `nix flake check` over every host.
5. **Avoid quadratic folds.** `foldl' (a: b: a // b) {}` copies the set each
   time. Use `listToAttrs`, `mergeAttrsList` or `genAttrs`.
6. **Many outputs:** `nix-eval-jobs` evaluates in parallel with a memory limit
   per worker. Use fewer workers if memory runs out.

## Builds

- **Filter the source** with `lib.fileset`. `src = ./.` rebuilds when a README
  changes.
- **Split dependencies from your code**, as crane and `buildGoModule` do, so a
  one-line change does not rebuild them.
- **Small builds:** raise `max-jobs`. **One huge build:** raise `cores`. The
  two multiply, so the product should fit the machine's CPU and memory.
- **Get a cache hit.** An overlay on a low-level package rebuilds everything
  above it. Override it only where it is needed.

## Closure size

- Use the right output: `lib.getLib`, `lib.getBin`, or the `dev`, `doc` and
  `man` splits.
- Remove stray references with `removeReferencesTo`, and stop them coming back
  with `disallowedReferences`.
- Put build tools in `nativeBuildInputs`.

Show the gain with `nix path-info -Sh` before and after.
