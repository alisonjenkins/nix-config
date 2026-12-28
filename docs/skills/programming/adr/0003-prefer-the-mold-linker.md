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
native Linux and macOS links in Rust, C, C++, cgo and .NET Native AOT, with
the working setting for each. `SKILL.md` routes to it, and the Rust, Go and
C# files point at it. It covers new setups and linker or build-speed work,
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
- Blood is left out: `blood guide ffi` (0.0.25) lists no way to pick a linker.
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

## Revisit when

- mold's macOS support leaves beta, or a Mac build with it goes wrong.
- mold changes licence again, or stops being maintained.
- Another linker is clearly faster on the same workloads.
