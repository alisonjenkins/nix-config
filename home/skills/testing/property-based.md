# Property-based testing

## When it beats examples

Example-based tests check the cases you thought of. Property-based tests
generate cases you did not, and shrink any failure to the smallest reproducing
input, usually the bug in its clearest form.

Reach for it when:

- the input space is large or structured (parsers, serialisers, path handling,
  date arithmetic, anything taking arbitrary text or bytes);
- there is a rule that must hold for *all* inputs, not just the three in the
  ticket;
- you are fixing a boundary bug and suspect there are siblings, such as
  off-by-one, empty, exactly-one, maximum, negative zero, non-ASCII.

Keep example tests too. They document intent and pin the specific regression;
properties cover the space between them.

## Choosing a property

The hard part is naming a rule true for every input, not the library. Four
shapes cover most cases:

- **Round-trip.** `decode(encode(x)) == x`. The highest value per line of test
  code. Applies to serialisation, escaping, compression, URL and path handling.
- **Invariant.** Something true of the output regardless of input: the result
  is sorted; length is preserved; the total is unchanged; no field is null.
- **Oracle.** Compare against a slower, obviously-correct implementation, or
  against the old implementation you are replacing. Ideal for optimisations
  and rewrites, where "same answer as before" *is* the specification.
- **Idempotence.** `f(f(x)) == f(x)`. Normalisation, deduplication, and
  anything touching an external system (which the `programming` skill already
  requires to be idempotent, so this tests a rule you already hold).

If no property comes to mind, that is a finding about the code: a contract that
cannot be stated over all inputs is usually unclear.

## Practical notes

- **Constrain the generator to the real domain.** A property that fails on an
  input the system can never receive is noise; encode the precondition in the
  generator, not in a skipped assertion.
- **Reproduce the failure before fixing it.** Every library prints the failing
  seed or case; pin it as a plain example test so the regression stays covered
  after the generator moves on.
- **Watch the runtime.** Properties run hundreds of cases; a slow function
  under a property is a slow test suite. Lower the case count for expensive
  properties rather than deleting them.

Libraries: Rust `proptest` or `quickcheck`; Python `hypothesis`; TypeScript /
JavaScript `fast-check`; Blood `verify`.

## Test your tests: saboteurs

A green suite is only evidence if it can go red. Deliberately break the code
(invert a condition, drop a line, return a constant), then confirm a test
fails. If nothing does, the test was decorative.

This is the `debugging` skill's positive control, applied to your own harness.
Do it whenever you write a test for something you cannot easily run, and
whenever a suite has stayed green suspiciously long through real changes.
Mutation-testing tools automate it, but doing it by hand on the one function
you care about takes a minute and catches the same class of problem.

Run a mutation pass incrementally. Once a script and its tests have a clean
run (every mutant killed, or each survivor accepted with a reason), that
result holds until one of them changes. Re-run only the pairs whose script or
tests you modified, and any pair that still has open survivors. Key the
result on a hash of both files: a script change can add an unkilled branch
even when the tests are untouched.

## Source

Adapted from The Pragmatic Programmer, 20th Anniversary Edition
(Thomas & Hunt), tips 71, 92. Full tip list: https://pragprog.com/tips/
