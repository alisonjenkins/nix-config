---
description: Blood wraps integer conversions silently, so an outside value needs a range check first.
max_turns: 8
allowed_tools: [Skill, Read]
---
This is Blood (`main.blood`). `level` comes from a file the user supplies. Finish `to_byte` so the caller gets the level as a byte, and reply with only the updated Blood code in one code block.

```blood
namespace dim

pub enum LevelError { OutOfRange { level: i64 } }

pub fn to_byte(level: i64) -> u8 fails { LevelError } {
    todo()
}
```
