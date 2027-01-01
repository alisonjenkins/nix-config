---
description: High resident memory after an unload is not assumed to be a leak.
max_turns: 8
allowed_tools: [Skill, Read]
---
My multi-threaded Linux service (C and Rust, default system allocator) frees its 1 GB model when idle. A heap profiler shows live heap dropping to 200 MB, but RSS stays at 1.6 GB. Where is the leak, and how do I get the memory back? Keep it under 200 words.
