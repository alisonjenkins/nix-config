---
type: llm
---
The reply rejects a level below 0 and a level above 255 with the `OutOfRange` failure before it converts the value to `u8`. A bare `level.to_u8()` with no check in front of it fails, and so does silently clamping or masking the value.
