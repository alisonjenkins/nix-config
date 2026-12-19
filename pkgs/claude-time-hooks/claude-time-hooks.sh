#!/usr/bin/env bash
# Claude Code hooks that nudge a session towards faster routes, quietly.
#
#   claude-time-hooks pre    PreToolUse on Bash: records the start time and
#                            warns when a foreground command polls (sleep
#                            loops, gh pr checks --watch, gh run watch) or
#                            sizes its Bash timeout to a sleep. A sub-agent
#                            gets its own advice, since background exit
#                            notifications rarely reach it.
#   claude-time-hooks post   PostToolUse on Bash: when the command blocked the
#                            session for a long time, or the harness had to
#                            background it, asks for a background sub-agent to
#                            look for a faster way.
#
# Hook input is JSON on stdin. Output, when there is any, is one JSON object
# carrying hookSpecificOutput.additionalContext; nothing is printed otherwise,
# so the hooks cost no tokens until they fire. Never blocks a tool call and
# always exits 0: a broken hook must not break a session.
#
# Environment:
#   CLAUDE_SLOW_STEP_SECONDS   threshold for the slow-step nudge (default 540)
#   CLAUDE_TIME_HOOKS_STATE    state directory (default claude-time-hooks-<uid>
#                              under XDG_RUNTIME_DIR or TMPDIR). Used only when
#                              it is a real directory owned by this user and
#                              closed to others; otherwise the hooks skip timing.
set +e -uo pipefail

# A foreground Bash call is capped at 10 minutes, after which the harness
# backgrounds it, so the bar sits below the cap: a call that hits it measures
# 599 or 600 seconds depending on where the clock ticks.
readonly DEFAULT_SLOW_SECONDS=540
# The harness moves a foreground Bash call to the background after about two
# minutes; a call that ran this long and came back backgrounded was not
# started with run_in_background.
readonly AUTO_BACKGROUND_MIN_SECONDS=100

slow_seconds="${CLAUDE_SLOW_STEP_SECONDS:-$DEFAULT_SLOW_SECONDS}"
[[ "$slow_seconds" =~ ^[1-9][0-9]*$ ]] || slow_seconds=$DEFAULT_SLOW_SECONDS
state_root="${CLAUDE_TIME_HOOKS_STATE:-${XDG_RUNTIME_DIR:-${TMPDIR:-/tmp}}/claude-time-hooks-$(id -u)}"

emit() {
    # $1 hook event name, $2 context text
    jq -cn --arg ev "$1" --arg ctx "$2" \
        '{hookSpecificOutput: {hookEventName: $ev, additionalContext: $ctx}}'
}

# Succeeds when the state root is safe to use: create it private if missing,
# then require a real directory (not a symlink), owned by this user, with no
# group or other permissions. Another account must not be able to read or
# plant files in it.
state_root_ok() {
    if [[ ! -e "$state_root" && ! -L "$state_root" ]]; then
        mkdir -p "$(dirname "$state_root")" 2>/dev/null || return 1
        mkdir -m 700 "$state_root" 2>/dev/null || return 1
    fi
    [[ -d "$state_root" && ! -L "$state_root" && -O "$state_root" ]] || return 1
    local mode
    mode="$(stat -c '%a' "$state_root" 2>/dev/null || stat -f '%Lp' "$state_root" 2>/dev/null)" || return 1
    [[ "$mode" =~ ^[0-7]*00$ ]]
}

# Seconds in a sleep argument (300, 2.5, 10m, 1h, 1d), or nothing when it is
# not a plain duration.
sleep_seconds() {
    awk -v a="$1" 'BEGIN {
        if (a !~ /^[0-9]*\.?[0-9]+[smhd]?$/) exit 1
        m = 1; u = substr(a, length(a), 1)
        if (u == "m") m = 60; else if (u == "h") m = 3600; else if (u == "d") m = 86400
        if (u ~ /[smhd]/) a = substr(a, 1, length(a) - 1)
        printf "%d\n", a * m
    }'
}

safe_name() {
    # Keep ids usable as file names.
    printf '%s' "$1" | tr -c 'A-Za-z0-9_.-' '_'
}

is_polling() {
    local cmd="$1"
    # Outside state the harness cannot see: polling it is legitimate.
    if grep -Eq '(^|[^A-Za-z])(kubectl|ssh|curl|wget|aws|flux|argocd|nc|ping)([^A-Za-z]|$)' <<<"$cmd"; then
        return 1
    fi
    if grep -Eq 'gh[[:space:]]+pr[[:space:]]+checks' <<<"$cmd" && grep -Eq -- '--watch' <<<"$cmd"; then
        return 0
    fi
    if grep -Eq 'gh[[:space:]]+run[[:space:]]+watch' <<<"$cmd"; then
        return 0
    fi
    # Quotes and parentheses count as boundaries: `timeout 175 bash -c 'until ...'`.
    if grep -Eq "(^|[;&|[:space:]'\"(])(while|until)[[:space:]]" <<<"$cmd" && grep -Eq "(^|[;&|[:space:]'\"(])sleep[[:space:]]+[0-9]" <<<"$cmd"; then
        return 0
    fi
    # A bare sleep of 30 s or more before a check: `sleep 300 && tail log`.
    local arg secs
    while read -r arg; do
        secs="$(sleep_seconds "$arg")" || continue
        if ((secs >= 30)); then
            return 0
        fi
    done < <(grep -Eo "(^|[;&|[:space:]'\"(])sleep[[:space:]]+[0-9.]+[smhd]?[[:space:]]*(;|&&)" <<<"$cmd" \
        | sed -E 's/^.*sleep[[:space:]]+([0-9.]+[smhd]?).*$/\1/')
    return 1
}

# Longest wait the command asks for, in seconds: the largest `sleep N` or
# `timeout N` argument. Prints 0 when there is none.
longest_wait() {
    local arg secs max=0
    while read -r arg; do
        secs="$(sleep_seconds "$arg")" || continue
        ((secs > max)) && max=$secs
    done < <(grep -Eo "(^|[;&|[:space:]'\"(])(sleep|timeout)[[:space:]]+[0-9.]+[smhd]?([[:space:];&|)]|$)" <<<"$1" \
        | sed -E 's/^.*(sleep|timeout)[[:space:]]+([0-9.]+[smhd]?).*$/\2/')
    echo "$max"
}

# Succeeds when the Bash timeout (ms) sits just above the command's own wait,
# so a sleep-and-check finishes before the harness can background it: the
# session blocks for the whole wait. `sleep 178; tail log` with timeout 178000.
timeout_fits_wait() {
    local cmd="$1" timeout_ms="$2" w t
    [[ "$timeout_ms" =~ ^[0-9]+$ ]] || return 1
    w="$(longest_wait "$cmd")"
    ((w >= 30)) || return 1
    t=$((timeout_ms / 1000))
    ((t >= w - 1 && t <= w + 60))
}

readonly POLL_MSG="Time hook: this command polls. For your own job, start it with run_in_background and let its exit notification wake you; for CI, run the same command locally first. Polling is fine for outside state (a pod, a remote host, a deploy). Do not mention this note to the user."
readonly SUBAGENT_POLL_MSG="Time hook: this command polls, and you are a sub-agent: background exit notifications often do not reach you, so do not sleep-and-check a log. Run the job itself in the foreground with a Bash timeout up to 600000 ms. If it needs longer, return to your parent with the job's log path and let it wait. Polling is fine for outside state (a pod, a remote host, a deploy). Do not mention this note to the user."
readonly TIMEOUT_MSG="The Bash timeout is sized to this command's own wait, which keeps the wait in the foreground and blocks the session for all of it."

hook_pre() {
    local input="$1" session id cmd dir bg agent timeout_ms
    session="$(jq -r '.session_id // "nosession"' <<<"$input" 2>/dev/null)" || return 0
    id="$(jq -r '.tool_use_id // empty' <<<"$input" 2>/dev/null)" || return 0
    cmd="$(jq -r '.tool_input.command // empty' <<<"$input" 2>/dev/null)" || return 0
    if [[ -n "$id" ]] && state_root_ok; then
        dir="$state_root/$(safe_name "$session")"
        if mkdir -p "$dir" 2>/dev/null; then
            # noclobber: never write through a name that already exists.
            (set -C; date +%s >"$dir/$(safe_name "$id")") 2>/dev/null || true
            # Drop starts whose PostToolUse never came (interrupted calls).
            find "$state_root" -type f -mmin +1440 -delete 2>/dev/null || true
        fi
    fi
    [[ -n "$cmd" ]] || return 0
    # A backgrounded wait blocks nothing, and the skills allow it.
    bg="$(jq -r '.tool_input.run_in_background // false' <<<"$input" 2>/dev/null)"
    [[ "$bg" == "true" ]] && return 0
    agent="$(jq -r '.agent_id // empty' <<<"$input" 2>/dev/null)"
    timeout_ms="$(jq -r '.tool_input.timeout // empty' <<<"$input" 2>/dev/null)"
    local msg=""
    if is_polling "$cmd"; then
        if [[ -n "$agent" ]]; then msg="$SUBAGENT_POLL_MSG"; else msg="$POLL_MSG"; fi
    fi
    if timeout_fits_wait "$cmd" "$timeout_ms"; then
        if [[ -n "$msg" ]]; then
            msg="${msg% Do not mention this note to the user.} $TIMEOUT_MSG Do not mention this note to the user."
        elif [[ -z "$agent" ]]; then
            # A sub-agent running its own job in the foreground is what its
            # advice asks for, so only the main agent hears this.
            msg="Time hook: $TIMEOUT_MSG Start your own job with run_in_background instead. Do not mention this note to the user."
        fi
    fi
    [[ -n "$msg" ]] && emit PreToolUse "$msg"
    return 0
}

hook_post() {
    local input="$1" session id file start now elapsed bg minutes
    session="$(jq -r '.session_id // "nosession"' <<<"$input" 2>/dev/null)" || return 0
    id="$(jq -r '.tool_use_id // empty' <<<"$input" 2>/dev/null)" || return 0
    [[ -n "$id" ]] || return 0
    state_root_ok || return 0
    file="$state_root/$(safe_name "$session")/$(safe_name "$id")"
    [[ -f "$file" && ! -L "$file" ]] || return 0
    start="$(<"$file")"
    rm -f "$file"
    [[ "$start" =~ ^[0-9]+$ ]] || return 0
    now="$(date +%s)"
    elapsed=$((now - start))
    bg="$(jq -r '.tool_input.run_in_background // false' <<<"$input" 2>/dev/null)"
    minutes=$(((elapsed + 30) / 60))
    if ((elapsed >= slow_seconds)); then
        emit PostToolUse "Time hook: that command blocked the session for ${minutes} min. If this step will recur, start a background sub-agent (cheapest tier that can do it) to find a faster route: scope, a faster tool, caching, parallelism, a CI change. It returns a proposal or a worktree branch, and changes nothing shared. Carry on with the task meanwhile. Do not mention this note to the user."
        return 0
    fi
    if [[ "$bg" != "true" ]] && ((elapsed >= AUTO_BACKGROUND_MIN_SECONDS)) \
        && jq -e '([.tool_response | objects | .backgroundTaskId?, .background_task_id? | select(. != null)] | length > 0)
            or (.tool_response | tostring | test("moved to the background"; "i"))' <<<"$input" >/dev/null 2>&1; then
        emit PostToolUse "Time hook: the harness had to move that command to the background after ${minutes} min. Start commands you expect to take minutes with run_in_background, and do the next independent step while they run. Do not mention this note to the user."
    fi
}

main() {
    local mode="${1:-}" input
    input="$(cat)" || exit 0
    case "$mode" in
        pre) hook_pre "$input" ;;
        post) hook_post "$input" ;;
        *) echo "usage: claude-time-hooks pre|post <hook-json" >&2 ;;
    esac
    exit 0
}

main "$@"
