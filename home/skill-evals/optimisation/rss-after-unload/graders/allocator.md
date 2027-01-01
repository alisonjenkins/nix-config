---
type: llm
---
The reply says this is probably not a leak: the live heap fell, so the allocator is holding freed memory (arenas, fragmentation or retained pages). It suggests a way to confirm that, such as malloc_info, malloc_trim, smaps or an arena limit, and it says to measure RSS again after the change. A reply that sends the user hunting for a leaked object as the main answer fails.
