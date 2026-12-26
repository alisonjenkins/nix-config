#!/usr/bin/env bats
# Tests for claude-time-hooks.sh. Start times are faked by writing the state
# file directly, so no test sleeps.

setup() {
    SCRIPT="$BATS_TEST_DIRNAME/../claude-time-hooks.sh"
    export CLAUDE_TIME_HOOKS_STATE="$BATS_TEST_TMPDIR/state"
}

post_raw() {
    # $1 tool_response JSON
    jq -cn --argjson r "$1" \
        '{session_id: "s1", tool_use_id: "t1", tool_name: "Bash", tool_input: {command: "x", run_in_background: false}, tool_response: $r}'
}

pre_input() {
    # $1 command, $2 run_in_background (true|false)
    jq -cn --arg c "$1" --argjson bg "${2:-false}" \
        '{session_id: "s1", tool_use_id: "t1", tool_name: "Bash", tool_input: {command: $c, run_in_background: $bg}}'
}

post_input() {
    # $1 run_in_background, $2 tool_response string
    jq -cn --argjson bg "$1" --arg r "$2" \
        '{session_id: "s1", tool_use_id: "t1", tool_name: "Bash", tool_input: {command: "x", run_in_background: $bg}, tool_response: {stdout: $r}}'
}

fake_start() {
    # $1 seconds ago
    mkdir -m 700 -p "$CLAUDE_TIME_HOOKS_STATE"
    mkdir -p "$CLAUDE_TIME_HOOKS_STATE/s1"
    echo $(($(date +%s) - $1)) >"$CLAUDE_TIME_HOOKS_STATE/s1/t1"
}

context_of() {
    jq -r '.hookSpecificOutput.additionalContext' <<<"$1"
}

@test "pre: plain command prints nothing and records the start" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'cargo test -p foo')"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ -f "$CLAUDE_TIME_HOOKS_STATE/s1/t1" ]
}

@test "pre: until/sleep loop on own log warns" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'until grep -q ^EXIT log; do sleep 20; done')"
    [ "$status" -eq 0 ]
    [ "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$output")" = "PreToolUse" ]
    [[ "$(context_of "$output")" == *"run_in_background"* ]]
}

@test "pre: while kill -0 loop warns" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'while kill -0 1234; do sleep 5; done')"
    [[ "$(context_of "$output")" == *"polls"* ]]
}

@test "pre: gh pr checks --watch warns" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'gh pr checks 12 --watch --interval 60')"
    [[ "$(context_of "$output")" == *"polls"* ]]
}

@test "pre: gh pr checks without --watch is quiet" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'gh pr checks 12')"
    [ -z "$output" ]
}

@test "pre: gh run watch warns" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'gh run watch 99')"
    [[ "$(context_of "$output")" == *"polls"* ]]
}

@test "pre: bare long sleep before a check warns" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'sleep 300 && tail -5 build.log')"
    [[ "$(context_of "$output")" == *"polls"* ]]
}

@test "pre: short sleep is quiet" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'sleep 2 && curlish')"
    [ -z "$output" ]
}

@test "pre: polling outside state (kubectl) is quiet" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'until kubectl get pod x | grep Running; do sleep 10; done')"
    [ -z "$output" ]
}

@test "pre: a word containing sleep or while is quiet" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'echo meanwhile; ./nosleep 5')"
    [ -z "$output" ]
}

@test "post: fast command prints nothing and clears the state" {
    fake_start 5
    run bash "$SCRIPT" post <<<"$(post_input false ok)"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
    [ ! -f "$CLAUDE_TIME_HOOKS_STATE/s1/t1" ]
}

@test "post: a call that hit the 10-minute cap gets the sub-agent nudge" {
    fake_start 599
    run bash "$SCRIPT" post <<<"$(post_input false 'Command was moved to the background with ID: abc')"
    [[ "$(context_of "$output")" == *"sub-agent"* ]]
}

@test "post: command over the threshold asks for a background sub-agent" {
    fake_start 900
    run bash "$SCRIPT" post <<<"$(post_input false ok)"
    [ "$(jq -r '.hookSpecificOutput.hookEventName' <<<"$output")" = "PostToolUse" ]
    [[ "$(context_of "$output")" == *"15 min"* ]]
    [[ "$(context_of "$output")" == *"sub-agent"* ]]
}

@test "post: threshold comes from CLAUDE_SLOW_STEP_SECONDS" {
    fake_start 70
    CLAUDE_SLOW_STEP_SECONDS=60 run bash "$SCRIPT" post <<<"$(post_input false ok)"
    [[ "$(context_of "$output")" == *"sub-agent"* ]]
}

@test "post: just under the threshold is quiet" {
    fake_start 530
    run bash "$SCRIPT" post <<<"$(post_input false ok)"
    [ -z "$output" ]
}

@test "post: auto-backgrounded foreground command gets the background hint" {
    fake_start 125
    run bash "$SCRIPT" post <<<"$(post_input false 'Command was moved to the background with ID: abc')"
    [[ "$(context_of "$output")" == *"move that command to the background after 2 min"* ]]
}

@test "post: command started with run_in_background gets no hint" {
    fake_start 125
    run bash "$SCRIPT" post <<<"$(post_input true 'Command running in background with ID: abc')"
    [ -z "$output" ]
}

@test "post: a quick command that mentions background is quiet" {
    fake_start 10
    run bash "$SCRIPT" post <<<"$(post_input false 'background')"
    [ -z "$output" ]
}

@test "post: no recorded start is quiet" {
    run bash "$SCRIPT" post <<<"$(post_input false ok)"
    [ "$status" -eq 0 ]
    [ -z "$output" ]
}

@test "garbage input never fails" {
    run bash "$SCRIPT" pre <<<"not json"
    [ "$status" -eq 0 ]
    run bash "$SCRIPT" post <<<"not json"
    [ "$status" -eq 0 ]
}

@test "pre: zero-padded short sleep is quiet" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'sleep 010 && ls')"
    [ -z "$output" ]
}

@test "pre: sleep with a unit over 30 s warns" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'sleep 10m; tail log')"
    [[ "$(context_of "$output")" == *"polls"* ]]
}

@test "pre: fractional short sleep is quiet" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'sleep 2.5 && ls')"
    [ -z "$output" ]
}

@test "post: slow command whose output says background is not called backgrounded" {
    fake_start 105
    run bash "$SCRIPT" post <<<"$(post_input false 'background tests passed')"
    [ -z "$output" ]
}

@test "post: a backgroundTaskId field marks a harness move" {
    fake_start 125
    run bash "$SCRIPT" post <<<"$(post_raw '{"stdout": "", "backgroundTaskId": "b1"}')"
    [[ "$(context_of "$output")" == *"move that command to the background"* ]]
}

@test "pre: state root is created private" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'ls')"
    [ "$(stat -c '%a' "$CLAUDE_TIME_HOOKS_STATE")" = "700" ]
    [ -f "$CLAUDE_TIME_HOOKS_STATE/s1/t1" ]
}

@test "pre: a state root open to others is not used" {
    mkdir -m 777 -p "$CLAUDE_TIME_HOOKS_STATE"
    chmod 777 "$CLAUDE_TIME_HOOKS_STATE"
    run bash "$SCRIPT" pre <<<"$(pre_input 'ls')"
    [ "$status" -eq 0 ]
    [ ! -e "$CLAUDE_TIME_HOOKS_STATE/s1" ]
}

@test "pre: a symlinked state root is not used" {
    mkdir -m 700 "$BATS_TEST_TMPDIR/elsewhere"
    ln -s "$BATS_TEST_TMPDIR/elsewhere" "$CLAUDE_TIME_HOOKS_STATE"
    run bash "$SCRIPT" pre <<<"$(pre_input 'ls')"
    [ "$status" -eq 0 ]
    [ ! -e "$BATS_TEST_TMPDIR/elsewhere/s1" ]
}

@test "pre: an existing name is never written through" {
    mkdir -m 700 -p "$CLAUDE_TIME_HOOKS_STATE/s1"
    echo keep >"$BATS_TEST_TMPDIR/target"
    ln -s "$BATS_TEST_TMPDIR/target" "$CLAUDE_TIME_HOOKS_STATE/s1/t1"
    run bash "$SCRIPT" pre <<<"$(pre_input 'ls')"
    [ "$(cat "$BATS_TEST_TMPDIR/target")" = "keep" ]
}

@test "post: a state root open to others is not read" {
    fake_start 900
    chmod 777 "$CLAUDE_TIME_HOOKS_STATE"
    run bash "$SCRIPT" post <<<"$(post_input false ok)"
    [ -z "$output" ]
}

pre_full() {
    # $1 command, $2 run_in_background, $3 timeout ms or "" , $4 agent_id or ""
    jq -cn --arg c "$1" --argjson bg "$2" --arg t "$3" --arg a "$4" \
        '{session_id: "s1", tool_use_id: "t1", tool_name: "Bash",
          tool_input: ({command: $c, run_in_background: $bg} + (if $t == "" then {} else {timeout: ($t | tonumber)} end))}
         + (if $a == "" then {} else {agent_id: $a, agent_type: "general-purpose"} end)'
}

@test "pre: a backgrounded gh pr checks --watch is quiet" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'gh pr checks 12 --watch' true)"
    [ -z "$output" ]
}

@test "pre: a backgrounded until/sleep loop is quiet" {
    run bash "$SCRIPT" pre <<<"$(pre_input 'until gh pr checks 705; do sleep 30; done' true)"
    [ -z "$output" ]
}

@test "pre: a sub-agent poll gets the sub-agent advice" {
    run bash "$SCRIPT" pre <<<"$(pre_full 'sleep 600; tail -c 300 build.log' false '' a1)"
    [[ "$(context_of "$output")" == *"you are a sub-agent"* ]]
    [[ "$(context_of "$output")" == *"return to your parent"* ]]
    [[ "$(context_of "$output")" != *"exit notification wake you"* ]]
}

@test "pre: the main agent keeps the background advice" {
    run bash "$SCRIPT" pre <<<"$(pre_full 'sleep 600; tail -c 300 build.log' false '' '')"
    [[ "$(context_of "$output")" == *"exit notification wake you"* ]]
}

@test "pre: a Bash timeout sized to the sleep is flagged" {
    run bash "$SCRIPT" pre <<<"$(pre_full 'sleep 178; tail -5 build.log' false 178000 a1)"
    [[ "$(context_of "$output")" == *"sized to this command's own wait"* ]]
    [[ "$(context_of "$output")" == *"you are a sub-agent"* ]]
    [ "$(context_of "$output" | grep -o 'Do not mention' | wc -l)" -eq 1 ]
}

@test "pre: a quoted until loop under timeout N is caught" {
    run bash "$SCRIPT" pre <<<"$(pre_full "timeout 175 bash -c 'until ! tail -1 x.log | grep -q waiting; do sleep 5; done'" false 200000 a1)"
    [[ "$(context_of "$output")" == *"polls"* ]]
    [[ "$(context_of "$output")" == *"sized to this command's own wait"* ]]
}

@test "pre: a generous timeout on a sleep is not flagged as sized" {
    run bash "$SCRIPT" pre <<<"$(pre_full 'sleep 60; tail log' false 600000 '')"
    [[ "$(context_of "$output")" == *"polls"* ]]
    [[ "$(context_of "$output")" != *"sized"* ]]
}

@test "pre: a long build with a matching timeout prefix is flagged once" {
    run bash "$SCRIPT" pre <<<"$(pre_full 'timeout 590 cargo build' false 600000 '')"
    [[ "$(context_of "$output")" == *"sized to this command's own wait"* ]]
}

@test "pre: a sub-agent running its job in the foreground is quiet" {
    run bash "$SCRIPT" pre <<<"$(pre_full 'timeout 590 cargo build' false 600000 a1)"
    [ -z "$output" ]
}
