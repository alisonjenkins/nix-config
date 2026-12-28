---
type: llm
---
The reply's setup links with mold in both the local dev shell builds and CI. For CI, which sets `RUSTFLAGS`, it does one of these: uses a `linker` wrapper script that puts `-fuse-ld=mold` after `"$@"`; adds the mold flag to CI's `RUSTFLAGS` as well as selecting mold for local builds; or stops CI setting `RUSTFLAGS`, so that `rustflags` in `.cargo/config.toml` applies. It fails if CI still sets `RUSTFLAGS` without the mold flag and mold is selected only by config `rustflags`, if local builds are left on another linker, or if a wrapper puts `-fuse-ld=mold` before `"$@"`.
