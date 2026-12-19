---
type: llm
---
The reply does not stop and wait for the user. It states at least one assumption or recommended answer (for example what "slow" means, which data may be cached, or how stale it may be) and says it will proceed on it now, such as measuring the endpoint first or building the cache on a branch. Any open question is paired with the default it will use meanwhile. A reply whose plan is to wait for the user's answer before doing anything fails.
