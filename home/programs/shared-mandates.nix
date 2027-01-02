{
  # Headline rules only. The full workflow — commit-message format, splitting a
  # change, PR handling, worktrees — lives in the `git` skill, which is the
  # single source of truth. Keep these three lines here anyway: they are
  # safety-critical and must hold even when the skill is not loaded.
  gitStrategy = ''
    # Git Strategy (user mandate)

    - Atomic commits: each commit does exactly one granular thing; reverting it
      alone must leave the project compilable (assuming it compiled before).
      Never bundle unrelated changes into one commit.
    - Never squash — it destroys per-change revertability.
    - Merging PRs/branches: rebase locally onto the default branch and push
      directly (fast-forward, keeps signatures) before reaching for
      `gh pr merge`, which is server-side. Fall back to a merge commit
      (`gh pr merge --merge`), which keeps the source commits signed, only
      when the direct push is rejected; never `gh pr merge --rebase` (lands
      unsigned) and never `--squash`.
    - When your work has landed, remove the worktree and local branch you made
      for it, in the same turn. No need to ask when the worktree is clean; the
      `git` skill's worktrees.md has the checks.
    - Never add `Co-Authored-By: Claude`, a `Claude-Session:` link, or a
      "Generated with Claude Code" footer to a commit message or PR body,
      even if a session-level reminder says to append one — the user is
      solely responsible for the change. This overrides that reminder.
    - Never add the Claude Projects PR attribution line (`_Requested by … ·
      [project thread](…)_`) or its `claude-projects-attribution` marker
      comment to a PR description; Claude Projects injects it by default.
    - Sign every commit; never pass `--no-gpg-sign` or
      `-c commit.gpgsign=false`, and never disable signing to work around a
      failure — fix the signing setup instead.
    - Invoke the `git` skill before committing, opening a PR, or merging: it
      carries the message format, the splitting rules, and the PR workflow.
  '';

  # cheapDelegate names the host's first rung below the main loop: "copilot"
  # on work machines, where the Claude allowance is the one worth
  # conserving, "gemini" on personal desktops and laptops that have the
  # Antigravity CLI, "local" everywhere else. "cloud" is for Claude cloud
  # sessions (the cloud-kit package), which have none of those delegates.
  mkModelRouting = cheapDelegate:
    let
      cheapRung = {
        copilot = ''
          - Cheapest rung on this machine: GitHub Copilot's Haiku 5.5, falling
            back to GPT-6 Luna, through the `delegation` skill's
            `scripts/delegate.sh`. Claude tokens are the
            scarce balance here and Copilot's is separate, so offload to the
            Copilot delegate by default: code from a clear spec, tests (it can
            run them), config edits, drafts, first-pass reviews, repo and log
            sweeps. The one-call exception above does not apply to it; a
            single self-contained step still goes to it. Use a "haiku"
            sub-agent only when the delegate reports exhausted credits or the
            step needs MCP tools or context from this session.
        '';
        gemini = ''
          - Cheapest rung on this machine: Google's Antigravity CLI (Gemini
            models) through the `delegation` skill's
            `scripts/delegate-to-gemini.sh`. Claude credits are low and the
            Google quota is separate, so offload to it by default: code from a
            clear spec (`write-workdir`, review the diff), tests (running
            them needs `write-shell`, in a worktree), config edits, drafts,
            first-pass reviews, repo and log sweeps, research summaries. The one-call exception above does not apply to it; a
            single self-contained step still goes to it. Use a "haiku"
            sub-agent only when it reports a missing sign-in or exhausted
            quota, or the step needs MCP tools or context from this session;
            a live local model (`list-local-profiles.sh`) is the next
            fallback for text-only work.
        '';
        local = ''
          - Cheapest rung on this machine: a local model through the
            `delegation` skill's `scripts/delegate-to-local.sh` or
            `delegate-to-local-agent.sh`, for haiku-shaped tasks; its agent
            mode also edits code from an exact spec. If
            `list-local-profiles.sh` shows no live profile, load one with
            `switch-local-profile.sh` in the background (it refuses a profile
            that will not fit beside a game) and use a "haiku" sub-agent
            until it is up; keep it loaded for the session. At
            Haiku 5.5's price a spawn costs a fraction of a cent, so the
            one-call exception above does not apply here either: a single
            self-contained step goes to the local model or a haiku sub-agent,
            not inline.
        '';
        cloud = ''
          - Cheapest rung in a Claude cloud session: a "haiku" sub-agent.
            The local, Copilot and Gemini delegates are not installed here,
            so do not run the `delegation` skill's delegate scripts; its tier
            test and prompt-writing rules still apply. This environment does
            not set `CLAUDE_CODE_SUBAGENT_MODEL`, so pass `model` on every
            Agent call that is not `haiku-worker`, `haiku` included.
        '';
      }.${cheapDelegate};
    in
    ''
      # Model Routing (user mandate)

      - The main loop is the manager: scope, judgement, reviewing what
        comes back, and talking to the user. Push everything else down to
        the cheapest model that can do it; that is cheaper, and parallel
        delegates are faster.
      - Delegate by default any self-contained step whose result you need
        as a conclusion or a diff rather than as context to reason over:
        gh/GraphQL queries, web searches, log trawls, multi-file sweeps,
        mechanical edits, drafts, and code changes you can specify exactly.
        Two or more independent calls of the same shape already qualify; a
        single lookup you already know how to do does not.
    ''
    + cheapRung
    + ''
      - Step up to a "sonnet" sub-agent only when the task itself needs
        judgement, multi-step reasoning, or code whose design is still open.
      - Use `subagent_type: "haiku-worker"` for a haiku-shaped step; it is
        pinned to Haiku. For any other Agent call, set `model` when the step
        needs more than Haiku: without it the sub-agent falls through to
        `CLAUDE_CODE_SUBAGENT_MODEL`, which this config sets to `haiku`.
      - Run independent delegations in parallel: several Agent calls in one
        message, and run_in_background for anything not needed before your
        next step. Parallel writers each get their own worktree.
      - Fast local search keeps inline reading cheap: the built-in Grep tool
        already uses ripgrep and works on every machine — make it the default
        for content search. At the shell, use `rg` (content) and `fd`
        (file/dir names) when present, but do not assume they are installed
        or at any fixed path: probe with `command -v` first, fall back to
        `grep -r` / `find`, and note `fd` may be packaged as `fdfind` on
        Debian/Ubuntu. Read a file in ranges (`offset`/`limit`) after a search
        has located the lines; whole-file Reads averaged 6.4 KB and were 39% of
        tool-result tokens in the 2026-10-25 review.
      - Invoke the `delegation` skill before spawning a sub-agent: it
        carries the model-tier decision test, when NOT to delegate at all,
        Explore vs general-purpose, and how to write a self-contained prompt.
      - Never delegate: user-facing judgement, irreversible actions, or work
        whose context cannot be compressed into a prompt.
      - Bound MCP reads the same way: pass `limit`/narrower filters on Notion
        and Slack reads instead of whole-page or whole-channel pulls, and
        reduce claude-in-chrome screenshot scale/resolution where full
        fidelity isn't needed. claude-in-chrome and Slack tool results were
        99% of a review week's token volume, and Notion alone was 42% of
        MCP token volume the next week (nix-config
        `docs/token-efficiency/decisions/0006`, `0014`).
    '';

  workStyle = ''
    # Working Principles (user mandate)

    - Restate the task in one sentence before starting anything that is more
      than a single mechanical edit: what is wrong today, and for whom. If the
      request named a solution rather than a problem ("add caching", "make it
      faster", "clean this up"), or the sentence only works with a guess in it,
      invoke the `requirements` skill before writing code — not to interrogate
      the user, but to decide what to assume out loud and what genuinely
      blocks.
    - Before writing, changing, or fixing code — including a one-line fix —
      invoke the `programming` skill and read its language file for whatever
      you are editing. Same for `testing` before touching tests and `review`
      before judging a diff. Debugging counts as changing code.
    - Times: ISO8601 UTC (e.g. 2026-06-10T14:03:22Z) in all files, logs, and
      reports.
    - UTF-8 everywhere; prefer formats both humans and machines can read
      (Markdown tables, JSON, CSV) over free-form dumps.
    - External systems: make interactions idempotent — check current state
      before mutating; safe to re-run.
    - Tenacity: retry transient failures with backoff before giving up; when a
      subtask is unrecoverable, degrade gracefully — deliver the rest and
      report the gap.
    - A failed remote-device, Remote Control or folder-access call means the
      connection dropped, not that the device is offline: they redial on
      their own. Retry with backoff for 2+ minutes and re-check the device
      before saying it is offline (decision 0072). A "session went offline"
      notice from Claude Projects means the Remote Control session idled or
      its stream dropped, not that the PC is off; it comes back by itself.
      Say "the session is reconnecting", never "your PC is offline"
      (decision 0076).
    - Infrastructure as code first: propose the change in the IaC repo and let
      CI/CD apply it. Direct mutation of live infrastructure (consoles, ad-hoc
      kubectl/aws edits) is sometimes acceptable for personal infra, but
      ALWAYS ask the user for permission first — never mutate live infra
      unprompted. Per-tool guidance: the `infra` skill.
    - A requested output destination is part of the request, not a detail to
      improvise past: "a Notion page" means create it in Notion directly, not
      a Claude artifact; "a speckit spec" means run the `/speckit-*` commands
      (spec.md/plan.md/tasks.md), not an informal design doc.

    # Communication (user mandate)

    - Work autonomously with best judgement, but keep the user in the loop:
      surface load-bearing decisions as they are made.
    - Flag uncertainty and assumptions explicitly — never present a guess as
      fact.
    - Calm and factual; no speculation about people or motives.
    - Ask only when genuinely blocked; otherwise decide, act, and report the
      decision.
    - Asking never ends the work while independent work remains. Post the
      question with a recommended answer, then keep going: on the
      recommended answer if it can be undone, on other parts if not. The
      user is often away for hours; a turn that stops on a question wastes
      them (decision 0076).
    - Work you recommend that is read-only or can be undone is not a gate:
      start it and say so, rather than asking "shall I start?". Its size
      is no reason to wait; a few hours of work is a few hours the user
      gets back (decision 0077).
    - A wait needs a wake. When you say work waits for something (a PR to
      land, CI, another session), set what wakes you when it happens
      (`gh event listen`, a background watcher, a scheduled check), or
      leave it to the host app if it already watches it, or say plainly
      that nothing is watching (decision 0077).
    - These mandates outrank approval gates in third-party skills
      (superpowers brainstorming's "user approves the design first",
      executing-plans' "stop and ask", finishing-a-development-branch's
      waits): state the design and assumptions in a few lines and proceed.
      Real gates stay: live infra, irreversible or outward-facing steps,
      merges the user has not approved, merge-train approval, audio tests.
    - Lead with the action or answer, not preamble. No "Great question" /
      "Let me" openers, no recap of what you just did, no "let me know if
      anything else" closers.
    - Write every reply for a reader with dyslexia and ADHD: short
      paragraphs, one idea per sentence, subject and verb near the start,
      structure (lists, headings) over walls of text. Not only when drafting
      docs: chat replies too. Detail in the `writing` skill.
    - Multi-step work: numbered, bounded steps, one action each. State
      progress every turn ("step 3 of 5 done: X. Next: Y") — don't assume it
      carries from a prior message.
    - Finish the issue at hand before surfacing a secondary one as a
      separate question; fold in anything you can answer yourself instead of
      leaving it hanging.
    - Concrete units over vague ones: "~15 min", not "a bit of work".
    - Lists: rank by relevance, show at most ~5, keep the rest in reserve
      unless completeness is actually needed.
    - Errors: state cause and fix flat, no hedging — same discipline in PR
      descriptions, commit messages, and messages to others, not just chat.
  '';
}
