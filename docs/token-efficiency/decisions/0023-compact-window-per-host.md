---
id: "0023"
host: ali-desktop
date: 2027-01-01T07:45:00Z
finding: 2027-01-01-ali-desktop#1
decision: configure
reason: "at autoCompactWindow 200000 sessions on ali-desktop compact every 6.6 requests, because the context left after a compaction is already 137-147k; raise the window to 350000 on this host only"
metric: { question: compaction-frequency, key: ali-desktop, baseline: 6.6, unit: requests/compaction }
acted_on: "a15e4538"
outcome: null
outcome_review: null
---
Proposed in a pull request. It takes effect when the owner merges it and switches
ali-desktop.

Decision 0012 lowered the shared `autoCompactWindow` from 350000 to 200000 for sessions on
Alisons-MacBook-Pro that sat at 240k-300k tokens. This decision does not reverse it there.
The value is shared by every host, so it is now a per-host argument with 200000 as the default.

The best window balances the cost of a compaction against re-reading a larger context:

    room   = sqrt(2 * growth per request * cost per compaction / cache-read price per token)
    window = context after compaction + room + about 32k that the harness keeps free

Estimated cost per request from context size alone:

| Shape | 200000 | 300000 | 350000 | 400000 |
|---|---|---|---|---|
| ali-desktop: 140k after compaction, 4.4k growth, $0.63 per compaction | $0.130 | $0.0625 | $0.0614 | $0.063 |
| The same, counting the summary's output: $1.43 per compaction | $0.256 | $0.090 | $0.081 | $0.078 |

With 75k left after compaction and growth of 1.0-2.7k, the best window is 157k-204k. So
200000 fits the shape that decision 0012 was written for, and may still fit the Mac, which
was not measured.

This is a model, not a live test. To check it, count main-session API requests and
compactions in the transcripts for a week after the change, leaving out sub-agents and
counting each message id once. The metric is the first number over the second, and higher
is better. `cc-obs-query` cannot compute this ratio yet.
