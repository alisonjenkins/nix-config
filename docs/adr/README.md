# Architecture decision records

Each file here records one decision: what we chose, what we rejected, and the
evidence that settled it. Most of them cost hours or days to learn, usually
from something that looked right and was not. The configuration shows *what*
we do. These say *why*, so nobody has to rediscover it.

Read the relevant record before changing configuration it covers. If the
evidence changes, write a new record that supersedes the old one rather than
editing history.

## Remote Play and gaming on ali-desktop

Start with [`docs/steam-remote-play-streaming.md`](../steam-remote-play-streaming.md)
for how the pieces fit together, and
[`docs/remote-play-troubleshooting.md`](../remote-play-troubleshooting.md) when
something is wrong.

| # | Decision | Status |
|---|---|---|
| [0001](0001-record-decisions.md) | Record decisions as ADRs | Accepted |
| [0002](0002-virtual-output-for-remote-play.md) | Stream from a declared niri virtual output | Accepted |
| [0003](0003-steam-display-filter.md) | Correct Steam's desktop geometry in SDL, not X | Accepted |
| [0004](0004-stream-target-files.md) | Publish the stream target as files under `~/.local/state` | Accepted |
| [0005](0005-stream-mode-owns-stream-state.md) | One event-driven watcher owns all stream state | Accepted |
| [0006](0006-extest-remote-play-input.md) | Map Remote Play input to global coordinates in extest | Accepted, pending live test |
| [0007](0007-remote-play-game-mode.md) | Stream games in game mode, without gamescope | Accepted, pending live test |
| [0008](0008-steam-libva.md) | Give Steam a newer libva, and only Steam | Accepted |
| [0009](0009-gamescope-capabilities-and-bubblewrap.md) | Let bubblewrap run under gamescope's capabilities | Accepted |
| [0010](0010-niri-config-kdl.md) | Keep comments out of niri's KDL, validate the built config | Accepted |
| [0011](0011-mangohud-first-vulkan-layer.md) | Put MangoHud first in the Vulkan layer chain | Accepted |
| [0012](0012-size-output-from-client-reports.md) | Size the streamed output from what the client reports | Accepted |
| [0013](0013-disarm-on-client-disconnect.md) | Disarm on client disconnect, and never leave niri without an output | Accepted |
| [0014](0014-reannounce-steam-virtual-gamepads.md) | Re-announce Steam's virtual gamepads when Steam lists them | Accepted |
| [0015](0015-positioned-sink-for-stream-audio.md) | Stream audio through a positioned sink, chosen per client | Accepted |
| [0016](0016-performance-power-profile-during-vr.md) | Hold the performance power profile for a VR session's lifetime, event-driven | Accepted, causation unconfirmed |
| [0025](0025-steam-link-vr-stream-lifecycle.md) | Start a Steam Link VR stream on desktop capture, end it when SteamVR exits | Accepted, pending live test |
| [0028](0028-draw-cursor-into-vr-stream-capture.md) | Draw the cursor into the capture during a Steam Link VR stream | Accepted, pending live test |
| [0053](0053-tag-game-audio-streams-for-obs.md) | Tag game audio streams for OBS instead of routing them through a sink | Accepted, pending live test |
| [0054](0054-link-desktop-streams-to-an-obs-sink-by-title.md) | Link desktop streams to an OBS sink by title, not by app | Accepted, pending live test in OBS |
| [0067](0067-steam-frame-vr-stream-size-restart-and-idle.md) | Size VR streams for a headset's virtual screen, resume them after a restart, hold off idle while streaming | Accepted, pending live test |
| [0068](0068-extest-for-64-bit-steam.md) | Preload extest for the 64-bit Steam client as well as the 32-bit one | Accepted |
| [0069](0069-headset-launches-before-its-stream.md) | Take the game workspace when a client connects, and read a Frame's stated resolution | Accepted, pending live test |
| [0070](0070-free-the-pc-for-a-vr-session.md) | Free the GPU and CPU for a SteamVR session, from one session watcher | Accepted, pending live test |
| [0078](0078-follow-the-output-steamvr-captures.md) | Follow the output Steam captures for a Steam Link VR stream, giving up `steam` when it is a monitor | Accepted, pending live test |
| [0079](0079-start-a-root-unit-from-gamemode-hooks.md) | Cap nix-daemon from GameMode through a root unit, not set-property | Accepted |
| [0080](0080-fix-magic-pack-mod-data-with-kubejs.md) | Fix broken mod data in the magic pack with KubeJS files, not patched jars | Accepted |
| [0083](0083-record-mains-host-evaluation-on-each-push.md) | Record main's host evaluation on each push, not only on merge trains | Accepted |
| [0084](0084-evaluate-cve-scan-hosts-with-iets.md) | Evaluate the CVE scan's hosts with iets, falling back to Nix | Accepted |
| [0085](0085-evaluate-the-pr-check-with-iets.md) | Evaluate the PR check with iets, falling back to Nix | Accepted |

steam-command-runner has its own records in its repo, `docs/adr/`. Its
[0007](https://github.com/alisonjenkins/steam-command-runner/blob/main/docs/adr/0007-streamed-games-skip-gamescope.md)
and 0008 are the other half of this repo's 0007.

## ali-mba-linux (M1 MacBook Air, Asahi)

Start with [`docs/ali-mba-linux-hardware-video.md`](../ali-mba-linux-hardware-video.md)
for hardware video decode.

| # | Decision | Status |
|---|---|---|
| [0017](0017-ali-mba-linux-avd-vaapi.md) | Expose the M1 video decoder through VA-API, with avd-fw from master | Accepted, pending live test |
| [0018](0018-fresh-output-per-virtual-output-disable.md) | Build a fresh output each time the `steam` virtual output is turned off | Accepted |
| [0019](0019-virtual-output-projection.md) | Show virtual outputs on physical monitors through projections | Accepted, pending live test; overview columns superseded by 0020 |
| [0020](0020-virtual-output-overview-band.md) | Show virtual outputs in one overview band column | Accepted, pending live test |

## ali-desktop GPU

Start with [`docs/ali-desktop-gpu.md`](../ali-desktop-gpu.md) for the
current tuning and how to triage a GPU hang.

| # | Decision | Status |
|---|---|---|
| [0023](0023-gpu-undervolt-margin.md) | Undervolt the RX 9070 XT to -40mV, not to the edge | Accepted, pending soak |
| [0024](0024-amdgpu-kernel-parameters.md) | Override amdgpu kernel parameters only with a measured reason | Accepted |

## ali-desktop camera

| # | Decision | Status |
|---|---|---|
| [0061](0061-restart-camera-bridges-on-every-enumeration-and-decode-on-the-gpu.md) | Restart the camera bridges on every enumeration, and decode on the GPU | Superseded by 0072 |
| [0072](0072-one-decoder-owns-the-webcam.md) | One decoder owns the webcam: decode once in a Rust daemon, one loopback per consumer | Accepted, final numbers pending |

## Hetzner cluster

Start with [`docs/hetzner-inplace-patching-design.md`](../hetzner-inplace-patching-design.md)
for the plan, and [`docs/hetzner-k3s-live-maintenance.md`](../hetzner-k3s-live-maintenance.md)
for the live-maintenance runbook.

| # | Decision | Status |
|---|---|---|
| [0021](0021-patch-hetzner-master-in-place.md) | Patch the Hetzner master in place, and keep calls on a separate edge node | Proposed, superseded in part by 0060 |
| [0022](0022-encrypt-hetzner-volumes.md) | Encrypt every Hetzner data volume, behind a restore-tested backup | Proposed |
| [0026](0026-hetzner-worker-node-networking.md) | Keep Hetzner worker nodes usable: dial kubelets by name, heal a stuck Cilium host datapath | Accepted |
| [0060](0060-upgrade-the-hetzner-master-in-place-with-systemd-boot.md) | Upgrade the Hetzner master in place with systemd-boot, and defer the edge node | Accepted |

## Homelab

| # | Decision | Status |
|---|---|---|
| [0063](0063-unlock-homelab-luks-over-initrd-ssh-with-static-addresses.md) | Unlock homelab LUKS over initrd SSH, with static addresses and an on-host key | Accepted, pending live test |
| [0071](0071-run-homelab-vms-under-cloud-hypervisor.md) | Run homelab VMs under cloud-hypervisor, from an in-repo module | Proposed |

## CI

| # | Decision | Status |
|---|---|---|
| [0044](0044-parallel-pr-check.md) | Run the PR check's sections in parallel, one eval per output set | Accepted |
| [0074](0074-reuse-the-previous-trains-host-evaluation.md) | Reuse the previous train's host evaluation as the next train's base | Accepted |
| [0051](0051-register-time-box-and-probe-every-pin.md) | Register, time-box and probe every pin | Accepted |
| [0073](0073-try-a-pr-on-the-host-before-it-merges.md) | Try a PR on the host before it merges | Accepted |

## Build environment

| # | Decision | Status |
|---|---|---|
| [0043](0043-rust-build-cache.md) | Share Rust compilation through sccache and sweep stale target directories | Accepted |
| [0081](0081-remove-landed-worktrees-every-day.md) | Remove landed worktrees every day | Accepted |

## Memory tuning

| # | Decision | Status |
|---|---|---|
| [0056](0056-tune-vm-sysctls-for-zram-in-base.md) | Tune swap sysctls for zram in base, per host where disk swap exists | Accepted |

## Kernel options

| # | Decision | Status |
|---|---|---|
| [0057](0057-manage-kernel-options-through-kernel-tuning-profiles.md) | Manage kernel options through composable `modules.kernelTuning` profiles | Accepted |
| [0058](0058-set-swap-and-zswap-policy-by-swap-device.md) | Set swappiness and zswap by swap device type | Accepted |
| [0059](0059-tune-network-sysctls-by-machine-type.md) | Tune network sysctls by machine type, from sourced claims only | Proposed |

## VR foveated rendering

Start with the spec in
[`specs/005-vr-foveated-rendering-injector/`](../../specs/005-vr-foveated-rendering-injector/).

| # | Decision | Status |
|---|---|---|
| [0027](0027-fork-dxvk-for-foveated-rendering.md) | Add foveated rendering to D3D11 VR games by forking DXVK, behind an environment gate | Proposed |

## Claude Code context

Start with [`docs/memory-recall.md`](../memory-recall.md) for how the hook
works, how to enable it, and the benchmark results.

| # | Decision | Status |
|---|---|---|
| [0029](0029-embedding-retrieval-for-memory-and-skills.md) | Retrieve memories and skill sections by embedding, behind an option | Proposed; built and benchmarked; injection settings superseded by 0030 |
| [0030](0030-inject-confident-memories-and-use-a-catalogue.md) | Inject confident memories in full, and keep a names-only catalogue | Proposed; built and measured |
| [0031](0031-skill-hook-with-a-calibrated-floor-and-a-trial-log.md) | Inject skill sections above a calibrated floor, and trial both hooks with a log | Proposed; built, on trial on ali-desktop |
| [0032](0032-fail-closed-separate-index-server-and-telemetry.md) | Fail closed, index on a separate server, ship telemetry to Loki and Tempo | Proposed; built, on trial on ali-desktop |
| [0033](0033-route-more-work-to-cheap-delegates.md) | Route more work to cheap delegates; Haiku 5.5 first on Copilot | Accepted |
| [0038](0038-shorten-the-skill-listing-at-install-and-cap-injected-tokens.md) | Shorten the skill listing at install, and cap injected tokens | Proposed; built, off by default |
| [0039](0039-do-not-add-more-retrieval-machinery-to-the-memory-hook.md) | Do not add more retrieval machinery to the memory hook | Accepted; research closed |
| [0055](0055-hide-user-typed-and-unused-skills-from-the-listing.md) | Hide user-typed and unused skills from the model's listing | Accepted |
| [0072](0072-treat-a-failed-device-call-as-a-dropped-connection.md) | Treat a failed device call as a dropped connection, not an offline device | Accepted |

## Skills

Decisions about the skills collection under `home/skills/` as a whole.
Per-skill decisions live in [`docs/skills/`](../skills/README.md). A skill
cites a record here as "(decision NNNN)"; read it before changing the
rule. ADRs about the skill machinery (listing, retrieval, delegation) are
under Claude Code context.

| # | Decision | Status |
|---|---|---|
| [0064](0064-keep-skill-adrs-at-two-levels.md) | Keep skill ADRs at two levels, outside the skill files | Accepted |
| [0065](0065-skill-behaviour-evals-with-claude-plugin-eval.md) | Skill behaviour evals with `claude plugin eval`, one plugin per skill | Accepted, live baseline pending |
| [0066](0066-incremental-mutation-testing-for-skill-scripts.md) | Incremental mutation testing for skill scripts, keyed on script and test hashes | Accepted |
| [0082](0082-adopt-hire-your-mck-for-consulting-decks.md) | Adopt the hire-your-mck skill for consulting-style decks, pinned and patched for Nix | Accepted |

## Token efficiency and observability

Design: [`specs/007-local-observability-stack/`](../../specs/007-local-observability-stack/).

| # | Decision | Status |
|---|---|---|
| [0034](0034-observability-pod-via-podman-kube-play.md) | Run the observability stack as one pod with `podman kube play` | Accepted, pending the macOS spike |
| [0035](0035-disk-budget-reported-not-enforced.md) | Report the observability stack's disk budget instead of enforcing it | Accepted |
| [0037](0037-two-tier-unattended-token-review.md) | Review token use weekly in two tiers, unattended | Accepted; built, first real review pending (T061) |
| [0046](0046-trace-delegated-agy-calls-from-the-wrapper.md) | Trace delegated agy calls from the wrapper, as children of Claude's tool span | Accepted |
| [0047](0047-load-shared-skills-in-agy-through-a-declared-skills-json.md) | Load the shared skills in agy through a declared skills.json | Accepted |
| [0048](0048-route-agy-work-to-flash-through-a-pinned-subagent.md) | Route agy's work to Flash through a pinned subagent, and enforce it with an orchestrator | Accepted |
| [0052](0052-readiness-counts-from-the-first-probe.md) | Treat a store's first readiness answer as a probe artefact, not an outage | Accepted |
| [0075](0075-nudge-towards-faster-routes-with-silent-bash-hooks.md) | Nudge towards faster routes with silent Bash hooks | Accepted |
| [0076](0076-keep-working-after-a-question-and-read-offline-notices-as-reconnects.md) | Keep working after a question, and read "went offline" notices as reconnects | Accepted |
| [0077](0077-share-one-cargo-jobserver-and-fit-the-poll-guard-to-sub-agents.md) | Share one cargo jobserver, and fit the poll guard to sub-agents | Accepted |

## AI control centre

Design: [`specs/008-ai-control-centre/`](../../specs/008-ai-control-centre/).

| # | Decision | Status |
|---|---|---|
| [0040](0040-control-centre-store-liveness-event-feed.md) | Keep control-centre state in SQLite, judge liveness by process identity, and drive it from events | Proposed |
| [0041](0041-control-centre-code-home-cortexiphan-coupling.md) | Build the control centre in claude-monitor and couple loosely to cortexiphan | Proposed |
| [0042](0042-run-the-control-centre-web-view-as-a-user-service-everywhere.md) | Run the control-centre web view as a user service on every machine | Proposed |
| [0045](0045-keep-an-extra-fast-keyslot-on-the-home-luks-volumes.md) | Keep an extra fast keyslot on the home LUKS volumes | Accepted |

## Project management

| # | Decision | Status |
|---|---|---|
| [0049](0049-select-the-pm-backend-on-every-call.md) | Select the pm backend on every call | Accepted |

## ali-desktop cooling

Start with [`docs/aquaero-config.md`](../aquaero-config.md) for the protocol
facts and findings.

| # | Decision | Status |
|---|---|---|
| [0077](0077-aquaero-config-in-user-space.md) | Configure the aquaero from user space, not from a kernel module | Accepted, first real write pending |

## Template

```markdown
# NNNN. Title in the imperative

- Status: Proposed | Accepted | Superseded by NNNN
- Date: YYYY-MM-DD

## Context
The problem, and the facts that constrain the answer. Quote log lines and
error text exactly: they are what someone will search for.

## Decision
What we do, in one paragraph. Name the files.

## Alternatives rejected
Each option we tried or considered, and the specific reason it failed.

## Consequences
What this costs, what it makes easy, what to watch for.

## Evidence
How we know. Commands, log lines, test names, commits.

## Revisit when
The observation that would make this decision wrong.
```
