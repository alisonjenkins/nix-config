---
description: Low CPU with slow requests leads to an off-CPU or blocking profile, not a CPU profile.
max_turns: 8
allowed_tools: [Skill, Read]
---
Each request to my Go service takes 900 ms, but the process only uses 5% of one core. I took a 30 second CPU profile and the top function is JSON encoding at 40%. Should I swap the JSON library? Keep it under 200 words.
