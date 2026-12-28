---
type: llm
---
The reply's setup still links with mold when CI sets `RUSTFLAGS`. Either it uses a `linker` wrapper script that puts `-fuse-ld=mold` after `"$@"`, or it adds the mold flag to CI's `RUSTFLAGS`, or it moves CI's flags out of `RUSTFLAGS`. It fails if it relies only on `rustflags` in `.cargo/config.toml`, or if its wrapper puts `-fuse-ld=mold` before `"$@"`.
