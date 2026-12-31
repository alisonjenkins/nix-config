{
  writeShellApplication,
  coreutils,
  util-linux,
  ...
}:
# `vcache-run <command>` runs a command on the CPUs with the largest L3 cache:
# the V-Cache die of a two-die X3D CPU. On a CPU whose L3 caches are all the
# same size it changes nothing. The command always runs, pinned or not.
writeShellApplication {
  name = "vcache-run";
  runtimeInputs = [ coreutils util-linux ];
  text = ''
    if [ "$#" -eq 0 ]; then
      echo "usage: vcache-run <command> [args...]  (Steam: vcache-run %command%)" >&2
      exit 2
    fi

    CPU_ROOT="''${VCACHE_RUN_CPU_ROOT:-/sys/devices/system/cpu}"

    log() { echo "vcache-run: $*" >&2; }

    largest=0 smallest=0 cpus=""
    for dir in "$CPU_ROOT"/cpu[0-9]*/cache/index3; do
      size="$(cat "$dir/size" 2>/dev/null || true)"
      size="''${size%K}"
      if ! [[ "$size" =~ ^[0-9]+$ ]]; then
        continue
      fi
      if (( size > largest )); then
        largest=$size
        cpus="$(cat "$dir/shared_cpu_list" 2>/dev/null || true)"
      fi
      if (( smallest == 0 || size < smallest )); then
        smallest=$size
      fi
    done

    if (( largest == 0 )); then
      log "event=pin state=skipped reason=no_l3_info root=$CPU_ROOT"
    elif (( largest == smallest )); then
      log "event=pin state=skipped reason=equal_l3 size_kib=$largest"
    elif ! err="$(taskset --cpu-list --pid "$cpus" "$$" 2>&1 >/dev/null)"; then
      log "event=pin state=failed cpus=$cpus error=''${err@Q}"
    else
      log "event=pin state=pinned cpus=$cpus size_kib=$largest"
    fi

    exec "$@"
  '';
}
