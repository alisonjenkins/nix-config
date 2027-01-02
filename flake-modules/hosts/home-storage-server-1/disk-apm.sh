#!/usr/bin/env bash
# disk-apm: stop the pool disks parking their heads every few idle seconds.
#
# Several disks power up at Advanced Power Management (APM) level 128, which
# parks the heads on short idles. By 2026-09-04 that had cost three Seagates
# 221k-336k load cycles. Level 254 stops it. The ATA standby timer is turned off
# too, so no disk spins down and stalls an NFS client.
#
# Safe to re-run: a disk already at the target is only read. Logs one line per
# disk, by serial. Exits 1 if a disk that has APM could not be set.
#
# Usage: disk-apm [--skip SERIAL]...
set -euo pipefail

readonly APM_TARGET=254
readonly HDPARM_TIMEOUT=30
readonly BY_ID_DIR="${DISK_APM_BY_ID_DIR:-/dev/disk/by-id}"
readonly SYS_BLOCK="${DISK_APM_SYS_BLOCK:-/sys/block}"
# Remembers which disks have had the standby timer turned off this boot, because
# hdparm cannot read that setting back.
readonly STATE_DIR="${RUNTIME_DIRECTORY:-/run/disk-apm}"

log() { printf '%s\n' "$*"; }

run_hdparm() { timeout "$HDPARM_TIMEOUT" hdparm "$@" 2>&1; }

one_line() { tr -s '\n\t ' ' ' <<<"$1"; }

# Prints a number, "off" or "unsupported". Fails, printing hdparm's output, when
# the disk did not answer.
read_apm() {
  local out
  out=$(run_hdparm -B "$1") || { one_line "$out"; return 1; }
  case "$out" in
    *"not supported"*) echo unsupported ;;
    *APM_level*=*off*) echo off ;;
    *)
      [[ $out =~ APM_level[[:space:]]*=[[:space:]]*([0-9]+) ]] || { one_line "$out"; return 1; }
      echo "${BASH_REMATCH[1]}"
      ;;
  esac
}

set_apm() {
  local disk=$1 serial=$2 before after out status=0
  before=$(read_apm "$disk") || { log "$serial: ERROR cannot read APM: $before"; return 1; }
  case "$before" in
    unsupported) log "$serial: no APM, nothing to set"; return 0 ;;
    off | "$APM_TARGET") log "$serial: APM $before, ok"; return 0 ;;
  esac

  out=$(run_hdparm -B "$APM_TARGET" "$disk") || status=$?
  after=$(read_apm "$disk") || { log "$serial: ERROR cannot read APM back: $after"; return 1; }
  if [[ $after == "$APM_TARGET" ]]; then
    log "$serial: APM $before -> $after"
    return 0
  fi
  log "$serial: ERROR APM still $after, wanted $APM_TARGET (hdparm exit $status: $(one_line "$out"))"
  return 1
}

# Not fatal: this cannot be read back, and APM is what parks the heads.
disable_standby_timer() {
  local disk=$1 serial=$2 out status=0
  [[ -e $STATE_DIR/$serial ]] && return 0
  out=$(run_hdparm -S 0 "$disk") || status=$?
  if ((status == 0)); then
    touch "$STATE_DIR/$serial"
    log "$serial: standby timer off"
  else
    log "$serial: WARNING standby timer not set (hdparm exit $status: $(one_line "$out"))"
  fi
}

is_rotational() {
  local node
  node=$(basename "$(readlink -f "$1")")
  [[ $(cat "$SYS_BLOCK/$node/queue/rotational" 2>/dev/null) == 1 ]]
}

main() {
  local -A skip=()
  while (($# > 0)); do
    case "$1" in
      --skip)
        (($# >= 2)) || { log "disk-apm: --skip needs a serial" >&2; exit 2; }
        skip[$2]=1
        shift 2
        ;;
      *) log "disk-apm: unknown argument: $1" >&2; exit 2 ;;
    esac
  done
  mkdir -p "$STATE_DIR"

  local disk serial seen=0 failed=0
  for disk in "$BY_ID_DIR"/ata-*; do
    [[ -e $disk && $disk != *-part[0-9]* ]] || continue
    is_rotational "$disk" || continue
    serial=${disk##*_}
    seen=$((seen + 1))
    if [[ -n ${skip[$serial]:-} ]]; then
      log "$serial: skipped by configuration"
      continue
    fi
    set_apm "$disk" "$serial" || failed=$((failed + 1))
    disable_standby_timer "$disk" "$serial"
  done

  log "checked $seen disks, $failed failed"
  ((failed == 0))
}

main "$@"
