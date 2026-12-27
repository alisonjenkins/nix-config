# Testing Blood

Blood is pre-1.0 and changes between releases. Read `blood guide testing` for
the installed version first; it wins where this file disagrees. Checked against
0.0.25.

- `blood test` is the bar, with `blood check` before it. `blood test` alone can
  pass while an untested function has a type error.
- **Read the counts, not only the exit status.** Passing results can be
  cached, so a repeat run may execute few or no tests: compare `executed=` with
  `cached=`. Set `BLOOD_NO_VERDICT_CACHE=1` to force a real run. A file that
  fails to load refuses the whole package.
- **Plain `assert a == b`** prints both sides on failure. `std.test.assert_eq`
  prints only its label.
- **Provide services, do not touch the machine**:
  `provide { std.sys.MemFs, std.sys.Stdio.Capture } { ... }`, plus
  `std.sys.Clock.Test` and `std.sys.Env.Test`. A test that needs a service
  nobody provides is refused at check, not run. No mocks are needed: see this
  skill's mocking policy.
- **A `(seed: u64)` test runs only seeds 0 to 7 by default.** That misses rare
  bugs. Widen it with `--seeds 0:1000` before trusting it. That run
  skips plain tests and still exits 0 when one is broken, so also run
  `blood test` on its own.
- **Use `(seed: u64, mut t: std.Tape)` for generated inputs.** Failures shrink
  to a small case. Run `blood test --fuzz 30s` on these; it skips plain and
  seed-only tests. Tape tests need the VM, so `--release` refuses them.
- **Paste the printed `rerun:` line** to replay a failure, then turn that case
  into a plain test.
- For properties, `blood pkg add verify --test` (fetches from the network),
  then `verify.property(seed: 1, trials: 200) { mut t => ... }`.
  **`verify.check` asserts nothing**: a false property passes silently unless
  you assert on its result. See `../property-based.md`.
- Test timing in virtual time, not with real sleeps: provide
  `std.tasks.Tasks.Deterministic` and `std.tasks.SimClock` together, and run
  with `--engine vm`. A native run refuses these tests. See
  `../../programming/concurrency.md`.
- To hold an allocation limit, put `@budget(max_heap_allocs: 0)` on a private
  wrapper the test calls, not on the function itself. Only a native run reports
  the breach clearly.
- **No built-in mutation tester was found.** Break the code by hand and check a
  test fails: see "saboteurs" in `../property-based.md`.
