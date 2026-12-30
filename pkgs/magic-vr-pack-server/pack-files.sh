# Sourced by entrypoint.sh. Players' own files may share a folder with the
# pack's, so the pack's files are tracked by a list instead of replacing the
# whole folder.

# sync_pack_files SRC DEST LIST: copy the files named in LIST (paths relative
# to SRC, one per line) into DEST. A file an earlier LIST named and this one
# does not is removed. DEST/.pack-files remembers the last LIST.
sync_pack_files() {
  local src="$1" dest="$2" list="$3" state="$2/.pack-files" f
  local -A shipped=()

  while IFS= read -r f; do
    shipped["$f"]=1
  done <"$list"

  if [ -f "$state" ]; then
    while IFS= read -r f; do
      case "/$f/" in */../*) continue ;; esac
      if [ -n "$f" ] && [ -z "${shipped[$f]:-}" ]; then
        rm -f "$dest/$f"
      fi
    done <"$state"
  fi

  for f in "${!shipped[@]}"; do
    mkdir -p "$dest/$(dirname "$f")"
    cp -f "$src/$f" "$dest/$f"
    chmod u+w "$dest/$f"
  done

  cp -f "$list" "$state"
  chmod u+w "$state"
}
