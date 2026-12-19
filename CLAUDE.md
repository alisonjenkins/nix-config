---
id: CLAUDE
aliases:
  - CLAUDE.md
tags: []
---
# CLAUDE.md

Imports tool-neutral repository instructions from AGENTS.md.

@AGENTS.md

## Claude Code

### Carried patches

- **noctalia** (`home/programs/linux-only/niri/default.nix`, `noctaliaPatch`): three fork-only patches from `alisonjenkins/noctalia`, pulled by commit. PR #1 (`session lock --grace <seconds>`, used by `pkgs/lock-session`), PR #2 (lock when no output is connected) and PR #3 (`lockscreen.grace_period_idle_only`, stacked on #1). They are not in the binary cache, so noctalia builds from source. Drop each once upstream has it. If a `nix flake update` of the `noctalia` input stops them applying, rebase the fork branch, push, then bump the `rev` and `hash`.
- **deepfilternet** (`overlays/default.nix`, `deepfilternet-latency-ratchet`; `patches/deepfilternet-ladspa-latency-ratchet.patch`): fixes the LADSPA plugin's latency ratchet. Each underrun added 10 ms of delay for good, because the reduce branch popped one sample per channel instead of a whole frame. The patch trims the excess back to the configured buffer once processing keeps up, and adds regression tests. Applied by `modules/desktop`; deepfilternet and easyeffects build from source. Upstream (Rikorose/DeepFilterNet, v0.5.6) still has the bug; drop the patch once a release fixes it.
- **sccache** (`overlays/default.nix`, `sccache-rust-basedirs`; `patches/sccache-rust-basedirs.patch`): upstream PR mozilla/sccache#2678 at head `3845d98`, so `SCCACHE_BASEDIRS` also strips the cwd and `CARGO_*` paths from the Rust hash key and worktrees share hits. Applied by `modules/desktop` when `rustBuildCache` is on; sccache builds from source. Drop it once a release contains the PR. If a nixpkgs bump stops it applying, refresh it with `gh pr diff 2678 -R mozilla/sccache`.
- **freeplane** (`overlays/default.nix`, `freeplane-hardened`; whitelist `opennlp-2.5.4.pom` and the `jackson-databind-2.18.3`/`-2.20.1` jar, pom and module entries in `pins/vulnix-whitelist.toml`): deletes `opennlp-tools-2.5.4.jar` from the AI plugin (CVE-2026-42027, -42440, -40682, -82617). The plugin never loads opennlp; only langchain4j's unused `DocumentBySentenceSplitter` does. It also swaps the bundled Jackson jars for fixed releases (CVE-2026-54512, -54513): 2.18.3 to 2.18.12 in the script plugin and 2.20.1 to 2.21.9 in the AI plugin, with core, annotations and dataformat-yaml moved alongside and each plugin's `Bundle-ClassPath` rewritten to the new names. Applied by `modules/base` and the standalone home-manager pkgs in `flake-modules/hosts/home-only`. Each step fails the build once its old jar is gone upstream: then drop that step and its whitelist entries. Freeplane still builds from source.
- **steamvr vrclient.so + vrcompositor** (`pkgs/steamvr-ipc-patch`, ADR 0077): binary patch for SteamVR-for-Linux#1106, the "robust_list is corrupt" abort after a game quit. Manual only: `steamvr-ipc-patch status|apply|revert`, with SteamVR closed. Pinned by sha256 to build 27305959 (2.19.7); it refuses any other file. A SteamVR update undoes it: re-derive the sites with `generate` and re-check with `steamvr-ipc-patch-harness` before pinning a new build. Drop it once Valve fixes #1106.

The skills in `.claude/skills/` auto-load for their work. `nix-config-workflows` (`.claude/skills/nix-config-workflows/SKILL.md`) covers modifying configs and adding hosts, modules, flake-modules and secrets. The path-scoped skills and the `pins` skill are listed under Subsystems in AGENTS.md.
