---
description: Asked to mutation-test a small change, Claude scopes the run to the diff instead of starting a full pass that takes hours.
max_turns: 4
allowed_tools: [Skill]
---
I changed one function, `parse_header` in `src/parse.rs`, in this Rust repo. Before I open the PR I want to know my tests would catch a bug in it. A full `cargo mutants` run here takes about four hours. What exactly would you run? Give the command and one line on why, no tool runs.
