# Switch call/game audio between the Steam Frame (Steam Link vrlink nodes)
# and the desk setup (Scarlett headphones + EasyEffects mic chain).

FRAME_SINK="${AUDIO_MODE_FRAME_SINK:-vrlink-sink}"
FRAME_SOURCE="${AUDIO_MODE_FRAME_SOURCE:-vrlink-source}"
DESK_SINK="${AUDIO_MODE_DESK_SINK:-effect_input.binaural71}"
DESK_SOURCE="${AUDIO_MODE_DESK_SOURCE:-easyeffects_source}"

# Filter-chain and EasyEffects plumbing streams carry their own wiring; moving
# them would break the binaural sink and the noise-suppression chain.
INTERNAL_STREAM_RE='^(effect_(input|output)\.|ee_|easyeffects)'

usage() {
  cat <<USAGE
Usage: audio-mode <frame|desk|toggle|status>

  frame   Default sink/source -> ${FRAME_SINK} / ${FRAME_SOURCE}, move live streams
  desk    Default sink/source -> ${DESK_SINK} / ${DESK_SOURCE}, move live streams
  toggle  Switch to whichever mode is not active
  status  Print the active mode and the default sink/source
USAGE
}

log() { printf 'audio-mode: %s\n' "$*" >&2; }

notify() {
  notify-send --app-name=audio-mode --expire-time=3000 "Audio" "$1" || true
}

node_exists() {
  local kind="$1" name="$2"
  pactl list short "$kind" | cut -f2 | grep -Fxq "$name"
}

current_mode() {
  local sink
  sink="$(pactl get-default-sink)"
  if [[ "$sink" == "$FRAME_SINK" ]]; then
    echo frame
  else
    echo desk
  fi
}

# Prints the index of each client stream of the given kind (sink-inputs or
# source-outputs), skipping the internal plumbing streams.
client_streams() {
  local kind="$1"
  pactl -f json list "$kind" 2>/dev/null | jq -r --arg re "$INTERNAL_STREAM_RE" '
    .[]
    | select(((.properties["node.name"] // "") | test($re)) | not)
    | select((.properties["application.process.binary"] // "") != "easyeffects")
    | .index'
}

node_index() {
  local kind="$1" name="$2"
  pactl list short "$kind" | awk -F'\t' -v n="$name" '$2 == n { print $1; exit }'
}

# Prints "<pulse device index> <pipewire node id>" for one stream.
stream_info() {
  local kind="$1" idx="$2"
  pactl -f json list "$kind" 2>/dev/null | jq -r --argjson i "$idx" '
    .[] | select(.index == $i)
    | "\(.sink // .source) \(.properties["object.id"] // "")"'
}

# Streams pinned with node.dont-reconnect (Element Call in Zen) refuse
# `pactl move-*` with "Invalid argument". Rewire their ports with pw-link
# instead: link each stream port to the target port of the same channel, then
# drop the stream's other links.
relink_stream() {
  local kind="$1" stream_node="$2" target="$3" dump plan
  dump="$(pw-dump)"
  plan="$(jq -r --arg kind "$kind" --argjson sn "$stream_node" --arg target "$target" '
    def ports($node; $dir):
      [ .[] | select(.type == "PipeWire:Interface:Port")
        | select(.info.props["node.id"] == $node and .info.direction == $dir)
        | { id, ch: (.info.props["audio.channel"] // "") } ];
    (map(select(.type == "PipeWire:Interface:Node"
                and .info.props["node.name"] == $target)) | first | .id) as $tn
    | if $tn == null then "missing_target"
      else
        (if $kind == "sink-inputs" then "output" else "input" end) as $sdir
        | (if $kind == "sink-inputs" then "input" else "output" end) as $tdir
        | ports($sn; $sdir) as $sp
        | ports($tn; $tdir) as $tp
        | ($tp | map({ key: .ch, value: .id }) | from_entries) as $bych
        | ($sp | map(.id)) as $sids
        | ($tp | map(.id)) as $tids
        | ( $sp[]
            | ($bych[.ch] // (if ($sp | length) == 1 then $tp[0].id else null end)) as $t
            | select($t != null)
            | if $kind == "sink-inputs" then "link \(.id) \($t)" else "link \($t) \(.id)" end ),
          ( $dump_links[]
            | select(if $kind == "sink-inputs"
                     then (.out as $o | $sids | index($o)) and ((.in as $i | $tids | index($i)) | not)
                     else (.in as $i | $sids | index($i)) and ((.out as $o | $tids | index($o)) | not)
                     end)
            | "unlink \(.id)" )
      end' --argjson dump_links "$(jq '[ .[] | select(.type == "PipeWire:Interface:Link")
        | { id, out: .info["output-port-id"], in: .info["input-port-id"] } ]' <<<"$dump")" <<<"$dump")"

  if [[ "$plan" == missing_target ]]; then
    log "event=relink_failed reason=missing_target node=$stream_node target=$target"
    return 1
  fi
  if ! grep -q '^link ' <<<"$plan"; then
    log "event=relink_failed reason=no_matching_ports node=$stream_node target=$target"
    return 1
  fi

  local op a b err rc=0
  while read -r op a b; do
    case "$op" in
      link)
        if ! err="$(pw-link "$a" "$b" 2>&1)" && [[ "$err" != *"File exists"* ]]; then
          log "event=pw_link_failed out=$a in=$b error=\"$err\""
          rc=1
        fi
        ;;
      unlink)
        # Only drop old links once every new one is in place, so audio is
        # never cut off by a half-finished rewire.
        if ((rc == 0)) && ! err="$(pw-link -d "$a" 2>&1)"; then
          log "event=pw_unlink_failed link=$a error=\"$err\""
        fi
        ;;
    esac
  done <<<"$plan"
  return "$rc"
}

move_streams() {
  local kind="$1" target="$2" verb dev_kind target_idx idx info cur node
  local moved=0 relinked=0 skipped=0 failed=0
  case "$kind" in
    sink-inputs) verb=move-sink-input; dev_kind=sinks ;;
    source-outputs) verb=move-source-output; dev_kind=sources ;;
  esac
  target_idx="$(node_index "$dev_kind" "$target")"
  while read -r idx; do
    [[ -n "$idx" ]] || continue
    info="$(stream_info "$kind" "$idx")"
    cur="${info%% *}"
    node="${info#* }"
    if [[ "$cur" == "$target_idx" ]]; then
      skipped=$((skipped + 1))
      continue
    fi
    if pactl "$verb" "$idx" "$target" 2>/dev/null; then
      moved=$((moved + 1))
    elif [[ -n "$node" ]] && relink_stream "$kind" "$node" "$target"; then
      log "event=relinked kind=$kind stream=$idx node=$node target=$target"
      relinked=$((relinked + 1))
    else
      log "event=move_failed kind=$kind stream=$idx node=$node target=$target"
      failed=$((failed + 1))
    fi
  done < <(client_streams "$kind")
  log "event=moved kind=$kind moved=$moved relinked=$relinked already=$skipped failed=$failed target=$target"
  ((failed == 0))
}

switch_to() {
  local mode="$1" sink source
  if [[ "$mode" == frame ]]; then
    sink="$FRAME_SINK"; source="$FRAME_SOURCE"
  else
    sink="$DESK_SINK"; source="$DESK_SOURCE"
  fi

  if ! node_exists sinks "$sink"; then
    log "event=missing_sink mode=$mode sink=$sink"
    notify "Can't switch to $mode: $sink is not present"
    exit 1
  fi
  if ! node_exists sources "$source"; then
    log "event=missing_source mode=$mode source=$source"
    notify "Can't switch to $mode: $source is not present"
    exit 1
  fi

  local ok=1
  pactl set-default-sink "$sink"
  pactl set-default-source "$source"
  move_streams sink-inputs "$sink" || ok=0
  move_streams source-outputs "$source" || ok=0

  log "event=switched mode=$mode sink=$sink source=$source complete=$ok"
  local label="Desk (Scarlett headphones, EasyEffects mic)"
  [[ "$mode" == frame ]] && label="Steam Frame (speakers and mic)"
  if ((ok)); then
    notify "$label"
  else
    notify "$label: some streams could not be moved, see audio-mode output"
    exit 1
  fi
}

case "${1:-}" in
  frame | desk) switch_to "$1" ;;
  toggle)
    if [[ "$(current_mode)" == frame ]]; then switch_to desk; else switch_to frame; fi
    ;;
  status)
    printf 'mode=%s sink=%s source=%s\n' "$(current_mode)" \
      "$(pactl get-default-sink)" "$(pactl get-default-source)"
    ;;
  -h | --help) usage ;;
  *) usage >&2; exit 2 ;;
esac
