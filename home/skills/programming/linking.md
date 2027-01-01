# Linking

Prefer [mold](https://github.com/rui314/mold) over `ld.bfd`, `gold`, `lld`
and Apple's `ld` for native Linux and macOS binaries: it is faster and
MIT-licensed (decision programming/0003).

## When to apply it
- Setting up a new project, or when the task is the linker or build speed.
  Do not switch a repo's linker inside unrelated work.
- Add mold in the same change to everything that builds the repo: dev shell,
  CI, Nix build inputs, container image. A committed `-fuse-ld=mold` fails
  the build wherever mold is missing (`invalid linker name in argument
  '-fuse-ld=mold'`).
- Probe with `command -v mold` and `mold --version`; do not assume it is
  installed.
- Leave Android on the NDK's linker, and wasm on its own. Scope the setting
  to the targets below.

## Rust
```toml
[target.'cfg(target_os = "linux")']
rustflags = ["-C", "link-arg=-fuse-ld=mold"]
```

Setting `RUSTFLAGS` drops this without a warning, and so does cargo-mutants
with `cap_lints`. If the repo does either, use a committed wrapper instead:
`linker = "tools/cc-mold"` under the same table, with an executable
`tools/cc-mold` containing

```sh
#!/bin/sh
exec "${CC:-cc}" "$@" -fuse-ld=mold
```

The flag goes after `"$@"`. Official toolchains on x86_64 Linux pass
`-fuse-ld=lld` and the last one wins, so a flag-first wrapper silently links
with LLD.

## C and C++
Pass `-fuse-ld=mold` when linking, with Clang or GCC 12.1 and later. For
older GCC use `-B<prefix>/libexec/mold`.

## Go
Plain `go build` uses Go's own linker, so mold changes nothing. It applies
only when cgo makes Go call the system linker:
`go build -ldflags '-linkmode=external -extldflags=-fuse-ld=mold'`. Do not
force external linking on pure Go just to use mold.

## C# (Native AOT)
Only `PublishAot` projects link natively. Set
`<LinkerFlavor>mold</LinkerFlavor>`, conditioned on a Linux target.

## Blood
Set `BLOOD_USE_MOLD=1` in the environment (0.0.25; `blood guide` does not
mention it). It covers small `--dev` and `blood test` links on Linux only.
Release builds stay on `ld.lld` by design, so do not try to force them.

- Put clang, `ld.lld` and mold 2.31 or later on `PATH`. Without `ld.lld`,
  Blood ignores mold and uses the system linker.
- It has no effect with nixpkgs' wrapped clang: Blood 0.0.25 cannot read the
  wrapper's linker line and quietly keeps `ld.lld`. Leave it unset there.
- Do not put `-fuse-ld=mold` in `ld_flags`, and do not set `BLOOD_LD` to mold.

## Nix
Add `mold` to the dev shell when the repo's own config picks the linker. To
switch a whole derivation or shell instead, use
`stdenvAdapters.useMoldLinker stdenv`.

## macOS
- Needs mold 3.1.0 or later; older versions do not link Mach-O. nixpkgs
  unstable still had 3.0.0 on 2026-12-28, so check the version.
- Clang finds it through a symlink named `ld64.mold` on `PATH`, then takes
  `-fuse-ld=mold`. In Cargo, add a `cfg(target_os = "macos")` table.
- Support is a beta. If a link fails or the binary misbehaves, go back to
  Apple's `ld` before debugging further. Try it on a Mac before committing it.

## Verify
On Linux, `readelf -p .comment <binary>` must name `mold`. An `LLD` line, or
no linker line (GNU ld), means the setting did not take. Then run the binary.
