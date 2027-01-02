# Usage: claude-scratch-clean <directory> <keep-days>
# Removes whole session folders in which nothing changed for <keep-days>.
# Runs at boot only: no Claude session is alive then, so none can lose files.
directory=$1
keep_days=$2
uid=$(id -u)
runtime_dir=${CLAUDE_SCRATCH_RUNTIME_DIR:-/run/user/$uid}

if [ -e "$runtime_dir" ]; then
  echo "user $uid is logged in, so a Claude session may be live: nothing removed"
  exit 0
fi

root=$directory/claude-$uid
if [ ! -d "$root" ]; then
  echo "$root does not exist yet: nothing to remove"
  exit 0
fi

# The globs below would follow these links and remove files elsewhere.
for folder in "$root" "$root/s"; do
  if [ -L "$folder" ]; then
    echo "$folder is a symlink: nothing removed"
    exit 0
  fi
done

shopt -s nullglob dotglob
removed=0
for entry in "$root"/* "$root"/s/*; do
  [ "$entry" = "$root/s" ] && continue
  # ctime, because copied files can keep an old mtime.
  if ! recent=$(find "$entry" -newerct "$keep_days days ago" -print -quit); then
    echo "kept $entry: cannot read all of it"
    continue
  fi
  [ -n "$recent" ] && continue
  # Copies of Nix store paths and Go's module cache hold read-only folders.
  if ! { find "$entry" -type d ! -perm -u=rwx -exec chmod u+rwx {} + && rm -rf -- "$entry"; }; then
    echo "could not remove all of $entry"
    continue
  fi
  removed=$((removed + 1))
done
echo "removed $removed entries unchanged for $keep_days days from $root"
