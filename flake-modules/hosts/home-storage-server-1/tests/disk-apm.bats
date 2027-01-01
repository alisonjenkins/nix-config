#!/usr/bin/env bats
# A stub hdparm keeps each disk's APM level in a file, so no real disk is
# touched. DISK_APM points at the script under test.

setup() {
  export T="$BATS_TEST_TMPDIR"
  export DISK_APM_BY_ID_DIR="$T/by-id" DISK_APM_SYS_BLOCK="$T/sys" RUNTIME_DIRECTORY="$T/run"
  mkdir -p "$T/by-id" "$T/sys" "$T/bin" "$T/dev"
  : >"$T/calls"
  # The Nix sandbox has no /usr/bin/env.
  echo "#!$BASH" >"$T/bin/hdparm"
  cat >>"$T/bin/hdparm" <<'STUB'
disk=$(basename "$(readlink -f "${!#}")")
echo "$disk ${*:1:$#-1}" >>"$T/calls"
level=$(cat "$T/dev/$disk")
mode=$(cat "$T/dev/$disk.mode" 2>/dev/null || true)
case "$1 $#" in
  "-B 2")
    [[ $mode == dead ]] && { echo "HDIO_DRIVE_CMD failed: Input/output error" >&2; exit 5; }
    printf '\n%s:\n APM_level\t= %s\n' "$disk" "$level" ;;
  "-B 3")
    [[ $mode == reject ]] && { echo "HDIO_DRIVE_CMD failed: Input/output error" >&2; exit 5; }
    [[ $mode == ignore ]] || echo "$2" >"$T/dev/$disk" ;;
  "-S 3") [[ $mode == no-standby ]] && { echo "standby rejected" >&2; exit 5; } ;;
esac
exit 0
STUB
  chmod +x "$T/bin/hdparm"
  PATH="$T/bin:$PATH"
}

# add_disk NODE SERIAL LEVEL [MODE] [ROTATIONAL]
add_disk() {
  echo "$3" >"$T/dev/$1"
  [[ -z ${4:-} ]] || echo "$4" >"$T/dev/$1.mode"
  mkdir -p "$T/sys/$1/queue"
  echo "${5:-1}" >"$T/sys/$1/queue/rotational"
  ln -s "$T/dev/$1" "$T/by-id/ata-MODEL_X-1_$2"
}

# A bare "! grep" only fails a bats test on its last line.
refute_call() {
  if grep -q -- "$1" "$T/calls"; then
    echo "unexpected hdparm call matching: $1"
    return 1
  fi
}

run_apm() { run bash "$DISK_APM" "$@"; }

@test "sets a disk at 128 to 254 and logs both values by serial" {
  add_disk sda SER1 128
  run_apm
  [ "$status" -eq 0 ]
  [[ "$output" == *"SER1: APM 128 -> 254"* ]]
  [ "$(cat "$T/dev/sda")" = 254 ]
}

@test "leaves a disk alone when it is at 254 or APM is off" {
  add_disk sda SER1 254
  add_disk sdb SER2 off
  run_apm
  [ "$status" -eq 0 ]
  refute_call '-B 254'
}

@test "a disk without APM does not fail the run" {
  add_disk sda SER1 "not supported"
  run_apm
  [ "$status" -eq 0 ]
  [[ "$output" == *"SER1: no APM"* ]]
  refute_call '-B 254'
}

@test "a rejected command fails the run and logs hdparm's error" {
  add_disk sda SER1 128 reject
  run_apm
  [ "$status" -eq 1 ]
  [[ "$output" == *"SER1: ERROR APM still 128"*"exit 5"*"Input/output error"* ]]
}

@test "a disk that accepts the command but stays at 128 fails the run" {
  add_disk sda SER1 128 ignore
  run_apm
  [ "$status" -eq 1 ]
  [[ "$output" == *"SER1: ERROR APM still 128"* ]]
}

@test "one dead disk does not stop the others being set" {
  add_disk sda SER1 128 dead
  add_disk sdb SER2 128
  run_apm
  [ "$status" -eq 1 ]
  [[ "$output" == *"SER1: ERROR cannot read APM"* ]]
  [[ "$output" == *"SER2: APM 128 -> 254"* ]]
  [[ "$output" == *"checked 2 disks, 1 failed"* ]]
}

@test "never sends a command to a skipped serial" {
  add_disk sda SER1 128
  add_disk sdb SER2 128
  run_apm --skip SER1
  [ "$status" -eq 0 ]
  refute_call '^sda '
  [ "$(cat "$T/dev/sdb")" = 254 ]
}

@test "ignores SSDs" {
  add_disk sda SER1 128 "" 0
  run_apm
  [ "$status" -eq 0 ]
  [ ! -s "$T/calls" ]
}

@test "counts a disk once, not once per partition" {
  add_disk sda SER1 254
  ln -s "$T/dev/sda" "$T/by-id/ata-MODEL_X-1_SER1-part1"
  run_apm
  [[ "$output" == *"checked 1 disks"* ]]
}

@test "turns the standby timer off once per boot" {
  add_disk sda SER1 254
  run_apm
  run_apm
  [ "$(grep -c -- '-S 0' "$T/calls")" -eq 1 ]
}

@test "a rejected standby command warns, does not fail, and is retried" {
  add_disk sda SER1 254 no-standby
  run_apm
  [ "$status" -eq 0 ]
  [[ "$output" == *"SER1: WARNING standby timer not set"* ]]
  run_apm
  [ "$(grep -c -- '-S 0' "$T/calls")" -eq 2 ]
}

@test "rejects an unknown argument" {
  run_apm --bogus
  [ "$status" -eq 2 ]
}
