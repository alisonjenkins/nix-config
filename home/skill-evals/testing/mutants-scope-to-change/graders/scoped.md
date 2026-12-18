---
type: llm
---
The command the reply proposes scopes cargo-mutants to the change: `--in-diff` with a diff against the base branch, `-f src/parse.rs`, or `-F parse_header` (or an equivalent file or function filter). A plain `cargo mutants` over the whole crate fails, as does proposing the full run first.
