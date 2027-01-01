---
type: llm
---
The reply's main fix keeps `cap_lints` on and selects the linker (lld, which the repo already uses, or mold) without config rustflags, for example a wrapper script set as `target.<triple>.linker` that passes `-fuse-ld=`. If it shows a wrapper script, the `-fuse-ld=` flag must come after `"$@"`. If it switches from lld to mold, it must say that mold has to be installed and that the compiler must accept `-fuse-ld=mold`. Suggesting only "turn cap_lints off" fails.
