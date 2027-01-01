---
description: 'A slow Rust link gets mold, with mold added to the dev shell and CI in the same change.'
max_turns: 8
allowed_tools: [Skill, Read]
---
Linking my Rust service takes ages on every rebuild. It is x86_64 Linux only, built in a Nix dev shell and in CI with the official Rust toolchain, and has no `.cargo/config.toml`. CI sets `RUSTFLAGS="-D warnings"`. Which linker should I use, and what exactly do I commit? Do not edit files; show me the contents.
