#!/usr/bin/env bash
# Copy a qcow2 image onto a block device in checked chunks. Safe to re-run:
# chunks that already match are skipped, so an interrupted copy carries on.
set -euo pipefail

die() { printf '%s ERROR: %s\n' "$(date -u +%FT%TZ)" "$*" >&2; exit 1; }
log() { printf '%s %s\n' "$(date -u +%FT%TZ)" "$*"; }

[ $# -eq 3 ] || die "usage: $0 <libvirt-domain> <source.qcow2> <target-device>"
domain=$1 src=$2 dst=$3
chunk=$((${CHUNK_MIB:-4096} * 1024 * 1024))

[ -f "$src" ] || die "source image $src not found"
[ -b "$dst" ] || [ -n "${ALLOW_FILE_TARGET:-}" ] || die "target $dst is not a block device"

exec 9>"/run/lock/copy-disk-image-$(basename "$dst").lock" || die "cannot open the lock file"
flock -n 9 || die "another copy to $dst is running"

domain_off() {
  [ "$domain" = - ] && return 0
  local state
  state=$(virsh -c qemu:///system domstate "$domain") || die "cannot read the state of $domain"
  [ "$state" = "shut off" ] || die "$domain is '$state', it must be shut off"
}

if [ -b "$dst" ]; then dst_size=$(blockdev --getsize64 "$dst"); driver=host_device
else dst_size=$(stat -c %s "$dst"); driver="file"; fi
size=$(qemu-img info -U -f qcow2 "$src" | sed -n 's/^virtual size:.*(\([0-9]*\) bytes).*/\1/p')
[ -n "$size" ] || die "cannot read the virtual size of $src"
[ "$size" = "$dst_size" ] || die "size mismatch: $src is $size bytes, $dst is $dst_size"

same() {
  local rc=0
  qemu-img compare -q -T none --image-opts "$1" "$2" || rc=$?
  [ "$rc" -le 1 ] || die "compare failed (exit $rc) at byte $offset"
  return "$rc"
}

copied=0 skipped=0 offset=0
while [ "$offset" -lt "$size" ]; do
  domain_off
  len=$((size - offset < chunk ? size - offset : chunk))
  s="driver=raw,offset=$offset,size=$len,file.driver=qcow2,file.file.driver=file,file.file.filename=$src"
  d="driver=raw,offset=$offset,size=$len,file.driver=$driver,file.filename=$dst"
  if same "$s" "$d"; then
    skipped=$((skipped + 1)); what="already matches"
  else
    qemu-img convert -n -t none -T none --image-opts --target-image-opts "$s" "$d" ||
      die "copy failed at byte $offset"
    same "$s" "$d" || die "chunk at byte $offset differs after copying"
    copied=$((copied + 1)); what="copied and checked"
  fi
  offset=$((offset + len))
  log "$(basename "$dst"): $((offset * 100 / size))% ($((offset / 1073741824)) GiB) $what"
done
log "$(basename "$dst"): DONE, $copied chunks copied, $skipped already matched"
