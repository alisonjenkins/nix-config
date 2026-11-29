#!/usr/bin/env bash
# Control the Qidi printer over Moonraker (port 7125).
#   printer.sh status
#   printer.sh start FILE.gcode --bed-clear
#       refuses unless the printer is idle and --bed-clear says the user has
#       confirmed the bed is clear and ready (the printer cannot see the bed)
#   printer.sh cancel
#   printer.sh off
#       idle printer only: case light off; box, nozzle, bed and chamber heaters off
# Host: QIDI_PRINTER_HOST if set, else the printer's DNS name (qidi-max4.lan,
# a DHCP reservation, so it survives IP changes) if it resolves, else the
# Qidi Studio physical-printer config (print_host only; the key and password
# fields are never read).
set -euo pipefail

command -v curl >/dev/null || { echo "curl not found" >&2; exit 1; }
command -v python3 >/dev/null || { echo "python3 not found" >&2; exit 1; }

default_name="qidi-max4.lan"
conf_dir="${QIDI_PRINTER_CONF_DIR:-$HOME/.config/QIDIStudio/user/default/physical_printer}"
host="${QIDI_PRINTER_HOST:-}"
if [[ -z "$host" ]] &&
  python3 -I -c 'import socket,sys; socket.gethostbyname(sys.argv[1])' "$default_name" 2>/dev/null; then
  host="$default_name"
fi
if [[ -z "$host" ]]; then
  echo "$default_name does not resolve; using the Qidi Studio config" >&2
  mapfile -t confs < <(find "$conf_dir" -maxdepth 1 -name '*.json' 2>/dev/null)
  [[ ${#confs[@]} -ge 1 ]] || { echo "no printer config in $conf_dir; set QIDI_PRINTER_HOST" >&2; exit 1; }
  [[ ${#confs[@]} -eq 1 ]] || { echo "${#confs[@]} printer configs in $conf_dir; set QIDI_PRINTER_HOST to pick one" >&2; exit 1; }
  conf="${confs[0]}"
  host="$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1]))["print_host"])' "$conf")"
fi
base="http://$host:7125"

state() {
  curl -fsS -m 10 "$base/printer/objects/query?print_stats&extruder&heater_bed&display_status" |
    python3 -I -c '
import json, sys
s = json.load(sys.stdin)["result"]["status"]
p, n, b = s["print_stats"], s["extruder"], s["heater_bed"]
pct = s["display_status"]["progress"] * 100
print("state=%s file=%s nozzle=%.0f/%.0f bed=%.0f/%.0f progress=%.0f%%"
      % (p["state"], p["filename"] or "-", n["temperature"], n["target"],
         b["temperature"], b["target"], pct))
'
}

case "${1:-}" in
  status)
    state ;;
  start)
    file="${2:?usage: printer.sh start FILE.gcode --bed-clear}"
    [[ -f "$file" ]] || { echo "no such file: $file" >&2; exit 1; }
    [[ "${3:-}" == "--bed-clear" ]] || {
      echo "refusing to start: confirm with the user that the bed is clear and ready, then pass --bed-clear" >&2
      exit 1
    }
    current="$(state)"
    echo "$current"
    case "$current" in
      state=standby*|state=complete*|state=cancelled*) ;;
      *) echo "refusing to start: printer is not idle" >&2; exit 1 ;;
    esac
    curl -fsS -m 300 -F "file=@$file" -F "print=true" "$base/server/files/upload"
    echo
    state ;;
  cancel)
    curl -fsS -m 10 -X POST "$base/printer/print/cancel"
    echo
    state ;;
  off)
    current="$(state)"
    echo "$current"
    case "$current" in
      state=standby*|state=complete*|state=cancelled*) ;;
      *) echo "refusing to switch off: printer is not idle" >&2; exit 1 ;;
    esac
    # LED_OFF is the printer's own macro; the firmware may relight the case
    # while the screen is awake (see printing.md).
    failed=0
    for script in LED_OFF DISABLE_BOX_HEATER M104%20S0 M140%20S0 M141%20S0; do
      echo "sending $script"
      curl -fsS -m 10 -X POST "$base/printer/gcode/script?script=$script" >/dev/null || {
        echo "failed: $script" >&2
        failed=1
      }
    done
    [[ "$failed" == 0 ]] || { echo "the printer is only partly switched off" >&2; exit 1; }
    curl -fsS -m 10 "$base/printer/objects/query?output_pin%20caselight" |
      python3 -I -c '
import json, sys
v = json.load(sys.stdin)["result"]["status"]["output_pin caselight"]["value"]
print("caselight=%s" % ("on" if v else "off"))
'
    state ;;
  *)
    echo "usage: printer.sh status | start FILE.gcode --bed-clear | cancel | off" >&2
    exit 2 ;;
esac
