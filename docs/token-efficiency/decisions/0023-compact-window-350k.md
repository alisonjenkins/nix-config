---
id: "0023"
host: ali-desktop
date: 2027-01-01T07:45:00Z
finding: 2027-01-01-ali-desktop#1
decision: configure
reason: "at autoCompactWindow 200000 sessions on ali-desktop compact every 6.6 requests, because the context left after a compaction is already 137-147k; raise the shared window to 350000"
metric: { question: compaction-frequency, key: ali-desktop, baseline: 6.6, unit: requests/compaction }
acted_on: "b146fd12"
outcome: null
outcome_review: null
---
Proposed in a pull request. It takes effect on each host when the owner merges it
and switches that host.

Decision 0012 lowered the shared `autoCompactWindow` from 350000 to 200000 for sessions on
Alisons-MacBook-Pro that sat at 240k-300k tokens. The review proposed 350000 on ali-desktop
only. The owner chose one value for every machine, so this decision replaces 0012.

The best window balances the cost of a compaction against re-reading a larger context:

    room   = sqrt(2 * growth per request * cost per compaction / cache-read price per token)
    window = context after compaction + room + about 32k that the harness keeps free

Estimated cost per request from context size alone:

| Shape | 200000 | 300000 | 350000 | 400000 |
|---|---|---|---|---|
| ali-desktop: 140k after compaction, 4.4k growth, $0.63 per compaction | $0.130 | $0.0625 | $0.0614 | $0.063 |
| The same, counting the summary's output: $1.43 per compaction | $0.256 | $0.090 | $0.081 | $0.078 |

Only ali-desktop was measured. A host that holds much less after a compaction could cost
more at 350000. With 75k left and growth of 1.0-2.7k, the best window is 157k-204k, and the
model puts 350000 at 9-35% more per request than 200000. Measure the Mac after the switch. If
it has that shape, give it its own value.

This is a model, not a live test. To check it, count main-session API requests and
compactions in the transcripts for a week after the change, leaving out sub-agents and
counting each message id once. The metric is the first number over the second, and higher
is better. `cc-obs-query` cannot compute this ratio yet.
