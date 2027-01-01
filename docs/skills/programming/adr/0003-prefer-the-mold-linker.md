# 0003. Prefer the mold linker

- Status: Accepted
- Date: 2026-12-28

## Context

Linking is often the slowest step of an incremental native build. mold is a
fast linker, but two things stood against making it the default:

- **Licence.** mold 1.x was AGPL-3.0. mold 2.0.0 moved to MIT.
- **macOS.** Support was removed in 1.8.0 in favour of the separate `sold`,
  which is now archived. mold 3.1.0 (2026-12-24) links macOS programs again,
  for ARM64 and x86-64. Upstream calls this a beta.

## Decision

`home/skills/programming/linking.md` tells the agent to prefer mold for
native Linux and macOS links in Rust, C, C++, cgo and .NET Native AOT, and
for Linux dev and test links in Blood, with the working setting for each.
`SKILL.md` routes to it, and the Rust, Go, C# and Blood files point at it. It covers new setups and linker or build-speed work,
not unrelated changes to an existing repo.

For Rust, the wrapper form puts `-fuse-ld=mold` after `"$@"`. This refines
the example in testing/0001, whose decision still stands.

## Alternatives rejected

- **Keep lld or the platform default.** Slower in mold's own benchmarks. lld
  stays the default of official Rust toolchains on x86_64 Linux, so a repo
  without mold is still not on `ld.bfd`.
- **wild.** Also fast, and level with or slightly ahead of mold in a few of
  mold's own Apple M1 Ultra results, but slower at the median.
- **Linux only until macOS leaves beta.** Safer, but leaves Macs on a slower
  linker. The file asks for a try on a Mac first and falls back to Apple's
  `ld` instead.
- **Repeat the settings in each language file.** The availability, macOS and
  verification rules are the same for all of them, and C and C++ have no
  language file.

## Consequences

- A repo that selects mold must also provide it in every build environment.
- Blood gains little for now. Its compiler limits mold to small dev and test
  links on Linux, and with nixpkgs' clang wrapper the setting does nothing.
- On macOS the advice rests on upstream's release notes, not on our own test.

## Evidence

- Licence: <https://github.com/rui314/mold/releases/tag/v2.0.0> and the
  `LICENSE` file on the main branch.
- macOS: <https://github.com/rui314/mold/releases/tag/v3.1.0> and the README.
- Speed, from mold's README and not reproduced here: at the median 4.9x
  faster than lld and 1.9x faster than wild on Linux; 1.7x faster than
  Apple's `ld` linking Chromium on macOS.
- Tested 2026-12-28 on x86_64 Linux with mold 3.0.0 from nixpkgs. Each binary
  ran, and `readelf -p .comment` named the linker:

| Build | Setting | Linker used |
|---|---|---|
| Rust 1.100.1, official toolchain | none | LLD 23.1.5 |
| same | `rustflags` under `cfg(target_os = "linux")` | mold |
| same | wrapper, `-fuse-ld=mold "$@"` | LLD 23.1.5 |
| same | wrapper, `"$@" -fuse-ld=mold` | mold |
| same, `RUSTFLAGS` set | wrapper, `"$@" -fuse-ld=mold` | mold |
| Rust 1.99.1, nixpkgs, `RUSTFLAGS` set | `rustflags` in config | not mold |
| Rust 1.99.1, nixpkgs | `useMoldLinker`, no Cargo config | mold |
| GCC and Clang, C program | `-fuse-ld=mold` | mold |
| Go with cgo | `-linkmode=external -extldflags=-fuse-ld=mold` | mold |
| .NET 10 `PublishAot` | `LinkerFlavor=mold` | mold |

Blood 0.0.25, tested 2026-12-28 on x86_64 NixOS with clang and LLD 21.1.8 and
mold 3.0.0. The limits come from its source
(`compiler/drive_core/toolchain/`, `link_exec.blood` and `direct_ld.blood`).
"Fixed wrapper" is a test-only clang wrapper that changes one flag in the
linker line `clang -###` prints: `-dynamic-linker=PATH`, placed after the `-L`
flags, becomes two tokens placed before them. Blood's parser needs both
changes; either one alone still gave LLD.

| Clang | `BLOOD_USE_MOLD` | Build | Linker used |
|---|---|---|---|
| nixpkgs wrapper | `1` | `--dev` | LLD |
| fixed wrapper | unset | `--dev` | LLD |
| fixed wrapper | `1` | `--dev`, `blood test` | mold |
| fixed wrapper | `1` | `--release` | LLD |
| fixed wrapper, no `ld.lld` | `1` | `--dev` | GNU ld |

## Revisit when

- Blood reads the nixpkgs wrapper's linker line, or supports mold on macOS
  (<https://github.com/anomalyco/blood/issues/8104>). Issue 6005 fixed the
  first problem only for links that do not use this route.
- mold's macOS support leaves beta, or a Mac build with it goes wrong.
- mold changes licence again, or stops being maintained.
- Another linker is clearly faster on the same workloads.
