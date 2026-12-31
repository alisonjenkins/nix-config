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
- **ncro** (`modules/ncro/package.nix`): rewrites four crate blocks in ncro's `Cargo.lock` to fixed `rustls-webpki`, `webpki-root-certs`, `ctutils` and `cmov` versions. Keep `importCargoLock`: the CVE scan cannot see crates inside a vendor derivation. Drop it once upstream's lock has these versions.
- **gamemode** (`modules/desktop/game-priority.nix`; `patches/gamemode-renice-inherited-boost.patch`): GameMode 1.8.2 renices a game only when its nice is exactly 0, and a game started from Steam inherits ananicy's -5, so it refused every one. The patch raises any nice between the configured value and 0. `nix build .#game-priority` tests it. Drop the patch once upstream does this.
- **freeplane** (`overlays/default.nix`, `freeplane-hardened`; `overlays/freeplane-pin-deps.gradle`, `overlays/freeplane-deps.json`): changes freeplane's Gradle build so no vulnerable artifact is fetched or installed. It drops the ospackage, OWASP dependency-check and version-check plugins, which the Nix build never runs; they alone pulled in maven 3.1.1, plexus-archiver 4.2.3, commons-compress 1.21, gson 2.3.1 and jackson-databind 2.19.0. It also excludes opennlp (CVE-2026-42027 and others; only langchain4j's unused `DocumentBySentenceSplitter` loads it), and resolves jackson 2.18.x to 2.18.12 and 2.20.x to 2.21.9 (CVE-2026-54512, -54513). The dependency lock is regenerated to match, and postFixup fails the build if opennlp or an affected jackson jar is installed again. Applied by `modules/base` and the standalone home-manager pkgs in `flake-modules/hosts/home-only`. After a freeplane bump, rerun the lock's update script (command in the overlay comment), from a machine that can reach resources.knopflerfish.org; cloud sessions can't. Drop each step once freeplane ships it.

The skills in `.claude/skills/` auto-load for their work. `nix-config-workflows` (`.claude/skills/nix-config-workflows/SKILL.md`) covers modifying configs and adding hosts, modules, flake-modules and secrets. The path-scoped skills and the `pins` skill are listed under Subsystems in AGENTS.md.
