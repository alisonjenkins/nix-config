# Running a token review

The unattended runner (`observability-stack-review`, ADR 0037) runs weekly when
`modules.observabilityStack.review.enable` is set, and writes to the review state
directory (default `~/.local/state/token-review/`): `digests/<date>-<host>.json`,
`findings/<date>-<host>.md` and `failures/` records. It has only run against fakes so far,
so check the newest `failures/` file first. This procedure is for a review run by hand,
or one that needs more than the runner's bounded drill-downs: the `cc-obs-query` commands
below, or the baseline digest (`cc-obs-query digest --baseline --since 7d`).

## Steps

1. **Get the digest.** Read the newest file in the state directory's `digests/`, or make
   one: `cc-obs-query digest --baseline --since 7d` (mechanical, no model). Check `stage1`
   (`model` or `baseline`), the `period`, `stack.gaps` and `own_cost`.
2. **Read the totals first.** Tokens, estimated cost, sessions. If the period is short or a
   gap covers most of it, say the review is thin and stop early.
3. **Rank.** For each question in the pack, take rows above its threshold. Order findings
   by estimated tokens saved per week, not by size alone: a tool that returns 40k tokens
   twice a week beats one that returns 2k a thousand times only if the arithmetic says so.
   Show the arithmetic.
4. **Drill into at most three items.** `cc-obs-query tool <name>`,
   `cc-obs-query session <id> --detail`, `cc-obs-query repeats`. Each is bounded; do not
   chase more than the top findings.
5. **Write at most five findings** in the format of
   `specs/007-local-observability-stack/contracts/review-formats.md`: title, estimated
   saving, evidence (references only), suggested action `build-tool`, `configure` or
   `dismiss`.
6. **Report your own cost.** Say what the review spent; it should be well under 1% of
   what it analysed.

## Starting questions

| Question | Look for | Usual fix |
|---|---|---|
| tool-result-size | Tools returning the most tokens per use | Bound or summarise the output, add `--limit`/filters |
| repeat-calls | Identical or near-identical calls in a session; big result then narrower query | A tool that does the narrow query directly |
| script-candidates | Repeated Bash shapes and sequences ranked by est. USD a script would remove (`automate`; needs the ledger's `command_shape`, else it groups by prefix hash and says so) | Write the script (`script`) or a narrower tool (`tool`) |
| skills-loaded-unused | Installed skills never activated, ranked by listing tokens (`top skill --unactivated`; unavailable until the ledger emits `cc_obs_ledger_skill_listed_tokens`) | Shorten the description of a heavy skill, drop it |
| mcp-idle-servers | MCP servers ranked by tool-result tokens, from the `mcp__<server>__` tool-name prefix (`top mcp --idle` lists connected-but-never-called servers once the ledger emits the connected gauge) | Remove or defer a heavy server |
| fixed-context-share | Share of the average request that is re-read fixed context (`total` row), and each component's part of it (instructions, listings, memory index) | Trim instruction files, move procedure into skills |
| reread-same-file | The same Read input repeated three or more times in a session (`repeats --tool Read`) | Keep the file in context, read a range once, or note it in the instructions |
| cache-hit-low-sessions | Sessions with a low cache hit ratio | Find what invalidates the cache (editing early context, timeouts) |
| subagent-overhead | Sub-agent types using the most tokens | Do the task inline or use a lighter agent type |
| memory-injected-ignored | Recall services matching on under half of requests | Raise the recall floor |
| compaction-frequency | Frequent compaction | Check the window first (see "Choosing the compaction window"), then smaller tool outputs, earlier delegation |
| recall-failures | Recall errors | Fix the embedder, not the prompt |
| agent-run-length | Sessions and sub-agents with 100 or more API requests (`top session --by requests`; needs the ledger's `cc_obs_ledger_requests_total`) | Cap or split a runaway agent, delegate in smaller steps |
| agent-context-growth | Sessions and sub-agents whose context grew 200k or more from the first turn to the largest (`top session --by context-growth`) | Compact or restart earlier, return summaries from sub-agents |
| costly-sessions | Sessions with the largest spend; open the top one with `session <id> --detail` | Delegate earlier, cap a runaway agent |
| model-spend | Models taking most of the spend | Pin a cheaper default for routine work |
| delegation-tier-fit | Sub-agent type and model pairs with the most spend; mechanical agents on a costly tier | Pin the agent to the cheaper tier |
| memory-injection-cost | Memory services injecting the most tokens | Lower the recall limit or token cap |

Questions the signals cannot answer yet are listed in `docs/token-efficiency/README.md`
under "Not yet answerable".

## Dismissed and repeated findings

`cc-obs-query` marks a finding that was dismissed before. Show it as dismissed with the
earlier reason; raise it again only if its figure has grown by the pack's
`regrowth_factor` (default 1.5x).

## Decision records

One per finding, in `docs/token-efficiency/decisions/NNNN-slug.md` (front matter in
`contracts/review-formats.md`): `build`, `configure` or `dismiss`, a one-line reason,
the host, the baseline figure and unit. Do not write `outcome` yourself on the day;
a later review measures it with `cc-obs-query compare <question> --a <before> --b <after>`
and proposes `effective`, `ineffective` or `inconclusive`.

A decision about a recurring setting needs a rate as its metric, such as requests per
compaction. A single session id stops moving when that session ends, so no later review can
measure it.

## Choosing the compaction window

A small window is not always cheaper. Each compaction rewrites the cache, and a window close
to the context left after a compaction makes sessions compact every few requests.

    room   = sqrt(2 * growth per request * cost per compaction / cache-read price per token)
    window = context after compaction + room + what the harness keeps free (about 32k)

Take the three inputs from the transcripts of the host the setting is for. Hosts differ, so
a shared value can suit one and hurt another. Measure again when the main model, the tool
set or the harness changes: on ali-desktop the same window went from about 31 requests per
compaction to 8 when the main model changed. The formula is a model, so confirm it
with a week of real figures (decision 0023).

## Lessons from the first manual review (2026-10-16, ali-desktop)

- **Check the instrument before ranking on it.** Run one `claude -p "..." --model haiku
  --output-format json` and compare its `total_cost_usd` and four token counts with the
  stack's figures for that session. They matched exactly. The census split did not: it put
  the memory index at 0.45k tokens when it measured about 4.6k, so a lever picked from it
  was wrong.
- **Window totals use `increase(...[7d])`.** An instant `sum(counter)` covers only series
  that are live now and read about 100x low. `obs:token_cost_usd_estimate` sums cumulative
  counters before any `increase()`, so it over-counts over a window; do not use it for totals.
- **Tokens and cost count different things.** `--by tokens` is new input and output only;
  cost includes cache reads and writes. Cache reads were about 70% of cost, so fixed context
  re-read from cache is where the money goes even when its token share looks modest.
- **Measure fixed context by removing one component at a time**, summing input, cache read
  and cache creation of the one request: `--strict-mcp-config` (MCP), `--disable-slash-commands`
  (skills), `--tools ""` (built-in tool schemas), `--setting-sources ""` (settings, CLAUDE.md,
  hooks). It was 53.8k tokens here: built-in tool schemas 17.8k, MCP 9.5k, settings 9.3k,
  skills 3.0k, system prompt about 14k.
- **`cache-hit-low-sessions` ranks sessions of five or more requests**, by cacheRead over
  cacheRead + cacheCreation + input across the window (`--min-requests N` changes the
  floor). Tiny sessions used to dominate it because their only requests include the cold
  start; do not read a low ratio from a session under five requests as a finding.
- **`top subagent` splits by agent and model.** A row is one agent on one model, with the
  row key and evidence reference `<agent>@<model>` (for example
  `general-purpose@claude-sonnet-5-5`, cited as `subagent:general-purpose@claude-sonnet-5-5`); `--format detailed` shows the model as its
  own field. The same agent on two models is two rows, so add them for an agent total.
- **A tool "saves tokens" only if it replaces the result.** A PostToolUse hook that only adds
  `additionalContext` adds tokens. Test replacement with a positive control: on Claude Code
  2.1.293, `updatedToolOutput` replaced a Bash result only as `{stdout, stderr, interrupted,
  isImage}`; a bare string was ignored.

## Provisional

The thresholds and the ranking weights are still untested beyond that one review.
