---
review: 2027-01-01-ali-desktop
host: ali-desktop
period: 2026-12-25/2027-01-01
pack_version: 1
own_cost_usd: 7
---
own_cost_usd counts this session's main-loop requests from 2027-01-01T07:35Z and leaves out compaction summaries. Totals: est. $3,820 at list price; claude-opus-5-6 96.4% of spend, Sonnet $110, Haiku $9; the six costliest sessions are about two thirds of it; fixed context 79.1% of each request (57.1% in 2026-11-12-ali-desktop). Gaps: 2,754 sub-agent runs left no transcript. Earlier decision: Sonnet general-purpose sub-agents cost $18.7 (0021 baseline $111.6), but the model key moved to claude-sonnet-5-6, so compare 0021 against both keys.

## 1. Sessions compact every 6 or 7 requests — est. saving about half of $1,490/week
Evidence: main-session transcripts since 2026-12-25T07Z, 15,567 requests and 2,348 first requests after a compaction (6.6 requests per compaction; 150–265 in early November). Examples: session:d01b9b4c-30dd-473e-8f34-887a076cc4fe (2,613 requests, 379 compactions), session:3ca0a02f (1,809 requests, 417 compactions). Compaction fires at about 168k tokens and the next request already holds 137–147k, which leaves 20–30k of room. Each one rewrites about 79k extra cache tokens, about $0.63 at the 1-hour write rate. That gives the $1,490, which excludes the summaries' own output (33–41k tokens each). It is a transcript estimate on another basis than the $3,820 total, so do not quote it as a share. The step down on 2026-12-22 coincides with the move from claude-opus-5-5 to claude-opus-5-6: on the same Claude Code version, 5.5 ran 31 requests per compaction and 5.6 ran 8. That is an association, not a controlled test. Suggested action: configure (`autoCompactWindow` 350000 on ali-desktop only, decision 0023). Status: proposed

## 2. The price table misses the model behind 96% of spend — instrument fix, no direct saving
Evidence: `home/modules/observability-stack/prices.nix` has no claude-opus-5-6 or claude-sonnet-5-6 row, so `obs:token_cost_usd_estimate` has no value for them. Its cache-read price for the 5.5 models is twice the current list price (Opus $0.40 against $0.20, Sonnet $0.20 against $0.10, checked 2027-01-01). It also prices cache writes at the 5-minute rate, while main sessions write at the 1-hour rate. Suggested action: configure (add the rows, correct the cache reads, add the 1-hour rate). Status: proposed

## 3. Fixed context is 79% of the average request — saving not estimated
Evidence: fixed-context-share `total` row. In one session's transcript, tool definitions were about 197k JSON characters and the system prompt about 61k. Most of that comes from the harness and its connectors, not from this repository. The memory index is over its load limit, so its last 8 of 144 lines are cut. Suggested action: configure (shorten the memory index lines; switch off connectors a session does not use). Status: proposed

## 4. Large Read then a narrower Read — est. $183/week, already dismissed
Evidence: repeat-calls tool:Read, 25 calls. Decision 0008 dismissed this pattern. Suggested action: dismiss. Status: proposed
