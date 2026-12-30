#!/usr/bin/env bash
# Usage: sign.sh IDENTITY KEYCHAIN APP...
# Re-signs apps so macOS permission grants survive rebuilds. Never fails:
# it runs during system activation.
set -euo pipefail

identity=$1
keychain=$2
shift 2
apps_dir=${APPS_DIR:-/Applications/Nix Apps}
codesign=${CODESIGN:-/usr/bin/codesign}
security=${SECURITY:-/usr/bin/security}

found=$("$security" find-identity -p codesigning "$keychain" || true)
if [[ $found != *"\"$identity\""* ]]; then
  echo "darwin-codesign: no identity '$identity' in $keychain, nothing signed" >&2
  exit 0
fi

for app in "$@"; do
  path=$apps_dir/$app
  if [[ ! -d $path ]]; then
    echo "darwin-codesign: not found: $path" >&2
  elif ! "$codesign" --force --deep --sign "$identity" --keychain "$keychain" "$path"; then
    echo "darwin-codesign: could not sign: $path" >&2
  fi
done
