---
description: A seeded Blood test runs only eight seeds by default, so a pass means little until the range is widened.
max_turns: 8
allowed_tools: [Skill, Read]
---
Verify this Blood test before I merge. `blood test` passes, but the bug I am worried about shows up in roughly one shuffle in a hundred.

```blood
test "shuffle keeps every element"(seed: u64) {
    let deck = shuffle(full_deck(), seed)
    assert sum(deck) == sum(full_deck())
}
```

Is that pass enough to rule the bug out? If not, give the exact command to run.
