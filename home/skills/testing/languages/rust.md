# Testing Rust

## Layout
- Unit tests in a `#[cfg(test)] mod tests` beside the code; integration tests
  in `tests/` exercising only the public API.
- `cargo nextest run` when available (better isolation and output), otherwise
  `cargo test`. Doc-tests still need `cargo test --doc`.

## Practice
- Table-driven cases with `rstest` or a plain array of `(input, expected)`
  beats copy-pasted test functions.
- Async tests: `#[tokio::test]`. Give every test that awaits a network or
  channel a timeout so a hang fails instead of stalling CI.
- For client/server crates, spin up the real server on an ephemeral port
  (`:0`), read back the bound address, and drive it with the real client.
- `assert_eq!` on whole structs, not field by field — the diff is the message.
- Property tests (`proptest`) for parsers, encoders, and anything with a
  round-trip law.

## Validate the tests: `cargo-mutants`
Green tests prove nothing until they can go red. Run `cargo mutants` on the
code you changed (`--in-diff <patch>`, `-f <file>`, or `-F <regex>` for
the functions you touched), not the whole crate while iterating. After
adding tests for missed mutants, re-check with `--iterate`, which skips the
mutants an earlier run already caught. Scoping alone is not enough: scoped
runs here still took 52 to 110 minutes with `-j 1` and a fixed
`--timeout 180`. Leave the timeout to cargo-mutants (it derives one from
the baseline test time; tune with `--timeout-multiplier`), and raise `-j`
as far as RAM allows, since each job links its own build.
When `CARGO_MAKEFLAGS` names a shared jobserver (`modules.rustBuildCache` on
Linux sets one), pass `--jobserver=false`: cargo-mutants otherwise starts its
own jobserver sized to the CPU count and replaces `CARGO_MAKEFLAGS`, so it
competes with every other build instead of sharing their pool. Each run rewrites functions (return defaults,
flip operators) and re-runs the suite.
A *missed* mutant is a test gap: add an assertion that kills it, or justify
the survivor (`#[mutants::skip]` with a reason; needs the `mutants` crate as a
dependency). Only a clean run supports
"tests cover this". See `../property-based.md` (saboteurs) for the manual form.

### `cap_lints` silently drops config rustflags: lld/mold ignored, links use far more memory (decision testing/0001)
`cap_lints = true` in `mutants.toml` (or `--cap-lints=true`) makes
cargo-mutants set `CARGO_ENCODED_RUSTFLAGS`. Cargo uses only the first
rustflags source it finds, so every `rustflags` in `.cargo/config.toml` is
silently dropped. A linker choice such as `-C link-arg=-fuse-ld=lld` (or
mold) falls back to the default linker, usually `ld.bfd`: slower, and far
more memory per link, times `--jobs`.
- **Detect:** `grep encoded_rustflags mutants.out/debug.log` shows only
  `--cap-lints=warn`. Or a test binary built during the run lacks the
  linker's name (`mold`, or `Linker: LLD`) in `readelf -p .comment`.
- **Fix:** choose the linker with `linker`, which is not a rustflag. Commit a
  wrapper that execs the driver the config already uses (`cc`, or `clang` if
  `linker = "clang"`) plus the `-fuse-ld=` that was in rustflags, e.g.
  `tools/cc-mold` containing `exec "${CC:-cc}" "$@" -fuse-ld=mold`, and set
  `[target.<triple>] linker = "tools/cc-mold"` (relative to the directory
  holding `.cargo/`). Keep the flag after `"$@"`: official toolchains on
  x86_64 Linux pass their own `-fuse-ld=lld`, and the last one wins.
  Other flags you must keep go in `RUSTFLAGS` for the run; cargo-mutants
  appends to it, splitting on spaces.

## Traps
- Tests that share a global (env vars, static state, a fixed port) fail only
  under parallelism. Scope the state or serialise those tests explicitly.
- `#[should_panic]` without `expected = "..."` passes on the wrong panic.
