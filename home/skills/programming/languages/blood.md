# Blood

Pre-alpha: syntax, `std` and tool flags change between releases, with no
backward compatibility before 1.0. Your memory of the language is stale or
invented. The installed compiler is the only reliable reference.

## Toolchain
- **Read the compiler's own guide before the first edit**: `blood --version`,
  `blood guide`, `blood guide std`, then the topic you need
  (`blood guide list` names them: `ownership`, `effects`, `packages`,
  `concurrency`, `testing`, `traps`, ...). Where it disagrees with this file,
  the guide wins.
- **Look names up, never guess them.** `blood map --sig 'std.text.*'` lists a
  namespace; `blood show SYM --sig`, `--docs` or `--callers` covers one name.
- Loop on `blood test` (`-k NAME` narrows it). Finish with all three clean:
  `blood check`, `blood lint`, `blood test`. **`blood test` alone passes while
  code no test reaches has a type error**; only `blood check` covers it.
- Fix the first diagnostic, then re-run. Later ones are often fallout, and
  most state the exact replacement, so follow the text before searching.
- There is no formatter. Match the neighbouring code.
- Pin the compiler with `toolchain:` in `workspace.blood` or `package.blood`.
  To upgrade, follow `blood guide upgrading` in its own commit: it previews
  source rewrites before applying them, and needs a clean tree.
- If Nix (or another package manager) supplies `blood`, bump that package
  instead. `blood update` and `blood toolchain` do not manage it.
- Faster dev and test links on Linux: opt in to mold, see `../linking.md`.

## Guard rails (mandatory)
- **Ask for the narrowest service**: `needs { std.sys.Fs }`, not
  `needs { std.sys.Host }`. The signature is then the list of what the
  function can touch.
- **`provide` real services only in `main` or a `test`.** A helper declares
  `needs` and lets its caller decide.
- **Write `caps` on every dependency and every workspace package**, `[]` when
  it needs nothing. Leaving it out allows everything.
- **`caps` is not a sandbox for what you hand over.** It limits what a package
  may `provide` for itself. A function with `needs { std.sys.Fs }` reads files
  under `caps: []` when the caller supplies the service, so read the `needs`
  of anything you call from a dependency.
- **Range-check before converting an integer** (see Traps). Give a bounded
  value a refinement type, `type Percent = u64 where self <= 100`: build it
  with `Percent.check(n)`, which returns an `Option`, when `n` comes from
  outside. `Percent(n)` traps on a bad value.
- `std.SecureMap` for keys an outsider controls. The plain maps do not resist
  crafted collisions.
- Crypto and TLS are unaudited. Do not protect real secrets or expose a
  service with them; put a proven proxy in front. See `../security.md`.

## Idioms
- **Name the failures you expect in `catch`.** `catch { _ => fallback }` and
  `expr ?? fallback` both throw the cause away. `blood lint` reports the
  first and not the second, so use `??` only where every failure really
  means the fallback.
- Declare failures as an enum in `fails { ... }` and pass them on with `?`.
  Traps are for bugs, not for bad input: a caller cannot catch one.
- Put the logic in functions with no `needs`, and keep files, clock and
  output at the edge. Tests then need no fakes.
- Parameters borrow. Repeat `mut` or `move` at the call site. When the
  compiler reports a moved or escaping value, prefer a view or a changed
  signature to a clone.
- Mark every item `pub` or `priv`. A bare `fn` is public, so helpers leak
  into the package's API.
- `linear` values (files, tasks, channels, locks) must be consumed on every
  path. Pair acquisition with `defer`, or use the scoped form.

## Concurrency
- Use the scoped forms (`scope`, `all`, `race`, `with_timeout`) so every task
  has an owner that joins it. See `../concurrency.md`.
- `Channel.new(0)` is **unbounded**, not a rendezvous channel. Pass a real
  capacity.
- Cancelling does not wake every blocking call. Use the `_timeout` form of a
  semaphore or latch wait inside cancellable work.
- `Mutex` re-entry traps. Do not call out to unknown code while holding one.

## Finding a library
Look before writing one. There is no central registry and `blood pkg` has no
search, so check these in order (tried 2026-12-27, all days old):
1. **`std` and Blood's own packages**: `blood map --sig 'std.*'` (inside a
   package), then the package list at the end of `blood guide packages`.
2. **Cells**, a community index of tagged packages
   ([site](https://r3diance.github.io/cells/)):
   ```sh
   curl -fsSL https://r3diance.github.io/cells/data/index.json |
     jq -r --arg q sqlite '.packages[] | select("\(.id) \(.description)" | test($q; "i"))
       | "\(.id) \(.version) \(.source) caps=\(.caps) \(.description)"'
   ```
3. **GitHub**, which also finds tools and untagged code the indexes miss:
   `gh search repos --topic blood-lang WORD` and
   `gh search code --filename package.blood WORD`.

Add a community package with `blood pkg add github:owner/repo@TAG`. A listing
is not a review: read the source, pin a tag, and set `caps`.

## C libraries
Read `blood guide ffi` first. Blood links to the C ABI only, so C++ and Rust
libraries need an `extern "C"` layer.
- **Do not write a bindings generator: one exists.**
  [blood-bindgen](https://github.com/DiegoCraft26/blood-bindgen) (Python, MIT)
  reads a C header and writes the `extern service`, structs and manifest
  (`generate`). It also compares hand-written bindings with the C header
  (`check`). Send gaps upstream instead of starting another.
- It worked here on zlib and SQLite. Read
  [blood-c-libraries.md](blood-c-libraries.md) before using it: steps, how to
  read its results, passing values, and a Nix shell that works.
- As of 0.4.0 (2026-12-27) `generate` takes C headers only. `check` also reads
  the `extern "C"` functions in a C++ or Objective-C file. Windows and Intel
  Macs are not supported. Check its README for the Blood versions it supports.
- Its `verify` command compiles and runs C built from the header. Use it only
  on headers you trust.

## Testing
See `../../testing/languages/blood.md`.

## Traps
These all pass `blood check`:
- **Integer conversion wraps silently**: `300.to_u8()` is 44 and
  `-1.to_u64()` is 18446744073709551615. Float to integer clamps instead, and
  NaN gives 0. Arithmetic does the opposite: overflow stops the program,
  in release builds too.
- **A trap skips `defer`.** Do not rely on `defer` to restore outside state
  after a bug; make start-up tolerate leftovers.
- **String indexes are bytes.** Slicing through a multi-byte character traps.
- **`"$user.name"` interpolates only `user`.** Write `"${user.name}"`.
- **`std.sys.Fs.write` creates files as mode 0600.** Other users cannot read
  them, whatever the umask allows.
- **`std.os.args()[0]` is the first argument**, not the program name.
