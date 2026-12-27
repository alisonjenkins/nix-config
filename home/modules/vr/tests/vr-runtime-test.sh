#!/usr/bin/env bash
# Drives vr-runtime against a throwaway HOME so the real runtime
# configuration is never touched. Usage:
#
#   bash vr-runtime-test.sh /path/to/vr-runtime
set -euo pipefail

VR_RUNTIME="${1:?usage: vr-runtime-test.sh /path/to/vr-runtime}"

fail() {
  echo "FAIL: $*" >&2
  exit 1
}

TMP="$(mktemp -d)"
# chmod first: one case deliberately makes a directory read-only to stand in
# for the Nix store, and an assertion failing inside it would otherwise leave
# a temp directory that cannot be removed.
trap 'chmod -R u+rwX "$TMP" 2>/dev/null || true; rm -rf "$TMP"' EXIT

export HOME="$TMP"
export VR_RUNTIME_SKIP_SERVICE=1
export VR_RUNTIME_WIVRN_JSON="$TMP/fake-wivrn/openxr_wivrn.json"
export VR_RUNTIME_STEAMVR_ROOT="$TMP/fake-steam/steamapps/common/SteamVR"
export VR_RUNTIME_OPENCOMPOSITE_ROOT="$TMP/fake-opencomposite/lib/opencomposite"
export VR_RUNTIME_STEAM_ROOT="$TMP/fake-steam"

mkdir -p \
  "$(dirname "$VR_RUNTIME_WIVRN_JSON")" \
  "$VR_RUNTIME_STEAMVR_ROOT" \
  "$VR_RUNTIME_OPENCOMPOSITE_ROOT"

cat > "$VR_RUNTIME_WIVRN_JSON" <<'EOF'
{"file_format_version":"1.0.0","runtime":{"name":"Monado","library_path":"/fake/libopenxr_wivrn.so"}}
EOF

cat > "$VR_RUNTIME_STEAMVR_ROOT/steamxr_linux64.json" <<'EOF'
{"file_format_version":"1.0.0","runtime":{"VALVE_runtime_is_steamvr":true,"name":"SteamVR","library_path":"/fake/vrclient.so"}}
EOF

cat > "$VR_RUNTIME_STEAMVR_ROOT/steamxr_linux32.json" <<'EOF'
{"file_format_version":"1.0.0","runtime":{"VALVE_runtime_is_steamvr":true,"name":"SteamVR","library_path":"bin/vrclient.so"}}
EOF

OPENXR="$HOME/.config/openxr/1/active_runtime.json"
OPENXR_I686="$HOME/.config/openxr/1/active_runtime.i686.json"
OPENVR="$HOME/.config/openvr/openvrpaths.vrpath"

# 1. status on a virgin HOME reports unset rather than crashing
out="$("$VR_RUNTIME" status)" || fail "status exited non-zero on a virgin HOME"
grep -qi "unset" <<<"$out" || fail "status did not report unset: $out"

# 2. switching to steamvr writes both files, SteamVR first in openvrpaths
"$VR_RUNTIME" steamvr >/dev/null || fail "steamvr switch exited non-zero"
grep -q "SteamVR" "$OPENXR" || fail "active_runtime.json does not name SteamVR"
python3 -c "
import json, sys
doc = json.load(open('$OPENVR'))
assert 'SteamVR' in doc['runtime'][0], doc['runtime']
assert len(doc['runtime']) == 2, doc['runtime']
assert doc['jsonid'] == 'vrpathreg', doc
" || fail "openvrpaths.vrpath does not list SteamVR first with OpenComposite second"

# 3. the steamvr manifest is SteamVR's own, not a hand-written stand-in
python3 -c "
import json
doc = json.load(open('$OPENXR'))
assert doc['runtime'].get('VALVE_runtime_is_steamvr') is True, doc
" || fail "active_runtime.json is not SteamVR's own shipped manifest"

# 3a. it is a symlink to SteamVR's manifest, as SteamVR's own "Set as
#     default" writes it. A copy makes SteamVR warn that OpenXR is "set to
#     another version of SteamVR" on every launch.
[ -L "$OPENXR" ] || fail "active_runtime.json is a copy, not a symlink to SteamVR's manifest"
[ "$(readlink "$OPENXR")" = "$(realpath "$VR_RUNTIME_STEAMVR_ROOT/steamxr_linux64.json")" ] \
  || fail "active_runtime.json links to $(readlink "$OPENXR"), not SteamVR's manifest"

# 3b. the 32-bit runtime is linked too. From 2.19 SteamVR also checks
#     active_runtime.i686.json against steamxr_linux32.json and shows the
#     "isn't set as the default OpenXR runtime" prompt when it is missing.
[ -L "$OPENXR_I686" ] || fail "active_runtime.i686.json is not a symlink to SteamVR's 32-bit manifest"
[ "$(readlink "$OPENXR_I686")" = "$(realpath "$VR_RUNTIME_STEAMVR_ROOT/steamxr_linux32.json")" ] \
  || fail "active_runtime.i686.json links to $(readlink "$OPENXR_I686"), not SteamVR's 32-bit manifest"

# 3c. SteamVR is recorded by its real path. SteamVR quits at launch when this
#     path is a symlink and any process named vrserver exists.
ln -s "$TMP/fake-steam" "$TMP/linked-steam"
VR_RUNTIME_STEAMVR_ROOT="$TMP/linked-steam/steamapps/common/SteamVR" \
  "$VR_RUNTIME" steamvr >/dev/null || fail "steamvr switch exited non-zero"
python3 -c "
import json, os
doc = json.load(open('$OPENVR'))
assert doc['runtime'][0] == os.path.realpath('$VR_RUNTIME_STEAMVR_ROOT'), doc['runtime']
" || fail "openvrpaths.vrpath records SteamVR through a symlink"

# 4. on a virgin file the config and log paths come from the Steam root, not
#    from the runtime path — deriving them from the runtime wrote
#    /nix/store/config on the WiVRn branch, where the runtime is OpenComposite
python3 -c "
import json
doc = json.load(open('$OPENVR'))
assert doc['config'] == ['$TMP/fake-steam/config'], doc['config']
assert doc['log'] == ['$TMP/fake-steam/logs'], doc['log']
" || fail "virgin-file config/log did not fall back to the Steam root"

# 5. a file carrying store paths from the buggy revision self-heals rather
#    than preserving the garbage
python3 - <<PY || fail "could not seed store-path garbage"
import json
q = "$OPENVR"
doc = json.load(open(q))
doc["config"] = ["/nix/store/config"]
doc["log"] = ["/nix/store/logs"]
json.dump(doc, open(q, "w"), indent=3)
PY
"$VR_RUNTIME" steamvr >/dev/null || fail "steamvr switch exited non-zero"
python3 -c "
import json
doc = json.load(open('$OPENVR'))
assert doc['config'] == ['$TMP/fake-steam/config'], doc['config']
assert doc['log'] == ['$TMP/fake-steam/logs'], doc['log']
" || fail "store-path config/log were preserved instead of healed"

# 6. config and log paths survive a switch — the Steam library is on a
#    separate mount on the real host, so they are not derivable from HOME
python3 - <<PY || fail "could not seed config/log paths"
import json
p = "$OPENVR"
doc = json.load(open(p))
doc["config"] = ["/media/elsewhere/Steam/config"]
doc["log"] = ["/media/elsewhere/Steam/logs"]
json.dump(doc, open(p, "w"), indent=3)
PY
"$VR_RUNTIME" wivrn >/dev/null || fail "wivrn switch exited non-zero"
python3 -c "
import json
doc = json.load(open('$OPENVR'))
assert doc['config'] == ['/media/elsewhere/Steam/config'], doc['config']
assert doc['log'] == ['/media/elsewhere/Steam/logs'], doc['log']
" || fail "switching clobbered the existing config/log paths"

# 7. switching to wivrn repoints OpenXR at the wivrn runtime, and drops the
#    32-bit SteamVR link so 32-bit apps do not still load SteamVR
grep -q "Monado" "$OPENXR" || fail "active_runtime.json does not name Monado"
[ ! -e "$OPENXR_I686" ] && [ ! -L "$OPENXR_I686" ] \
  || fail "active_runtime.i686.json still points at SteamVR after switching to wivrn"

# 8. the files must be writable, not store symlinks — the whole point
[ -w "$OPENXR" ] || fail "active_runtime.json is not writable; a switcher cannot work"
[ -w "$OPENVR" ] || fail "openvrpaths.vrpath is not writable; a switcher cannot work"

# 9. external_drivers is a list, never JSON null — vrpathreg consumers assume
#    an array, and the pinned manifest this replaced shipped []
python3 -c "
import json
doc = json.load(open('$OPENVR'))
assert isinstance(doc['external_drivers'], list), doc['external_drivers']
" || fail "external_drivers is not a list"

# 10. a read-only symlink standing in for leftover xdg.configFile management
#     is replaced, not written through. Writing through it lands in the Nix
#     store, fails, and leaves the file permanently unhealable.
readonly_target="$TMP/store-like/active_runtime.json"
mkdir -p "$TMP/store-like"
echo '{"runtime":{"name":"stale"}}' > "$readonly_target"
chmod 444 "$readonly_target"
chmod 555 "$TMP/store-like"
rm -f "$OPENXR"
ln -s "$readonly_target" "$OPENXR"
"$VR_RUNTIME" wivrn >/dev/null 2>&1 || fail "switch failed with a read-only symlink in place"
if [ -L "$OPENXR" ]; then
  fail "the symlink was followed instead of replaced"
fi
grep -q "Monado" "$OPENXR" || fail "the replaced manifest does not name Monado"
grep -q "stale" "$readonly_target" || fail "the read-only target was written through"
chmod 755 "$TMP/store-like"

# 11. status reflects the last switch
out="$("$VR_RUNTIME" status)"
grep -qi "wivrn" <<<"$out" || fail "status did not report wivrn: $out"

# 12. an unknown subcommand fails loudly rather than silently doing nothing
if "$VR_RUNTIME" nonsense >/dev/null 2>&1; then
  fail "unknown subcommand exited zero"
fi

echo "PASS: all vr-runtime assertions held"
