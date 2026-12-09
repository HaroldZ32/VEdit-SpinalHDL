#!/usr/bin/env bash
set -euo pipefail

usage() {
    cat >&2 <<'EOF'
Usage: tests/vepk-lifecycle-test.sh EDITOR_APPIMAGE_OR_APPDIR [--scala SCALA_ROOT_OR_VEPK] [--package SPINALHDL_VEPK]
EOF
    exit 2
}

[[ $# -ge 1 ]] || usage
project=$(realpath -- "$(dirname -- "${BASH_SOURCE[0]}")/..")
editor=$(realpath -e -- "$1")
shift

scala_input=""
full_package=""
while [[ $# -gt 0 ]]; do
    case "$1" in
        --scala)
            [[ $# -ge 2 ]] || usage
            scala_input=$(realpath -e -- "$2")
            shift 2
            ;;
        --package)
            [[ $# -ge 2 ]] || usage
            full_package=$(realpath -e -- "$2")
            shift 2
            ;;
        *)
            usage
            ;;
    esac
done

work=$(mktemp -d "${TMPDIR:-/tmp}/vedit-spinalhdl-vepk.XXXXXXXX")
trap 'chmod -R u+rwX -- "${work:?}" 2>/dev/null || true; rm -rf -- "$work"' EXIT

if [[ -d $editor && -x $editor/AppRun ]]; then
    app=$editor
elif [[ -f $editor && -x $editor ]]; then
    (cd "$work" && "$editor" --appimage-extract >/dev/null)
    app=$work/squashfs-root
else
    echo "Expected an executable VEdit AppImage or an extracted AppDir: $editor" >&2
    exit 2
fi

read -r plugin_id plugin_ver dep_id dep_ver < <(python3 - "$project/plugin/plugin.json" <<'PY'
import json
import sys

data = json.loads(open(sys.argv[1], encoding="utf-8").read())
dep = data["dependencies"][0]
print(data["id"], data["version"], dep["id"], dep["version"])
PY
)

vepk() {
    "$app/AppRun" --vepk "$@"
}

reject() {
    local desc=$1
    shift
    if "$@" >"$work/reject.log" 2>&1; then
        echo "FAIL $desc (command unexpectedly succeeded)" >&2
        return 1
    fi
    printf 'PASS %s\n' "$desc"
}

json_equal() {
    python3 - "$1" "$2" <<'PY'
import json
import sys

with open(sys.argv[1], encoding="utf-8") as a, open(sys.argv[2], encoding="utf-8") as b:
    if json.load(a) != json.load(b):
        raise SystemExit(f"Manifest JSON mismatch: {sys.argv[1]} vs {sys.argv[2]}")
PY
}

# 1. Build lightweight synthetic spinalhdl stage for deterministic reproducibility check.
light_stage=$work/stage/$plugin_id
mkdir -p "$light_stage/seed/coursier"
cp -a "$project/plugin/." "$light_stage/"
install -m 0644 "$project/LICENSE" "$light_stage/LICENSE"
printf 'lightweight-seed-placeholder\n' > "$light_stage/seed/coursier/marker"
: > "$light_stage/common-files.sha256"
printf '0123456789abcdef\n' > "$light_stage/cache-key"
chmod -R a+rX "$light_stage"

light_pkg=$work/$plugin_id-light.vepk
vepk pack "$light_stage" "$light_pkg"
copy_dir=$work/repro/$plugin_id
mkdir -p "$copy_dir"
cp -R "$light_stage/." "$copy_dir/"
touch -t 200101010101 "$copy_dir/plugin.json"
vepk pack "$copy_dir" "$work/$plugin_id-repro.vepk"
cmp "$light_pkg" "$work/$plugin_id-repro.vepk"
vepk validate "$light_pkg"
vepk inspect "$light_pkg" > "$work/$plugin_id-light-inspect.json"
json_equal "$project/plugin/plugin.json" "$work/$plugin_id-light-inspect.json"
printf 'PASS .vepk deterministic pack, validate & inspect :: %s (%s)\n' "$plugin_id" "$plugin_ver"

spinal_pkg=$light_pkg
if [[ -n $full_package ]]; then
    vepk validate "$full_package"
    vepk inspect "$full_package" > "$work/$plugin_id-full-inspect.json"
    json_equal "$project/plugin/plugin.json" "$work/$plugin_id-full-inspect.json"
    spinal_pkg=$full_package
    printf 'PASS .vepk validate & inspect (full package) :: %s\n' "$full_package"
fi

# 2. Retired native manifest fields and empty manifests are rejected.
retired_dir=$work/bad/retired-spinalhdl
mkdir -p "$retired_dir"
printf 'not a plugin\n' > "$retired_dir/libvedit_spinalhdl.so"
cat > "$retired_dir/plugin.json" <<'JSON'
{
  "schema": 2,
  "id": "retired-spinalhdl",
  "name": "Retired Native SpinalHDL",
  "version": "1.0.0",
  "target": "linux-x86_64",
  "runtime": "vedit-linux-x86_64-v1",
  "abi": 1,
  "dependencies": [],
  "library": "libvedit_spinalhdl.so"
}
JSON
reject "retired native library/abi manifest rejected" \
    vepk pack "$retired_dir" "$work/retired.vepk"

empty_dir=$work/bad/empty-plugin
mkdir -p "$empty_dir"
cat > "$empty_dir/plugin.json" <<'JSON'
{
  "schema": 2,
  "id": "empty-spinalhdl",
  "name": "Empty Plugin",
  "version": "1.0.0",
  "target": "linux-x86_64",
  "runtime": "vedit-linux-x86_64-v1",
  "dependencies": []
}
JSON
reject "manifest without entrypoint or contributions rejected" \
    vepk pack "$empty_dir" "$work/empty.vepk"

# 3. Prepare Scala dependency package (real --scala root/.vepk, or minimal valid Protocol v1 stub).
real_scala=false
if [[ -n $scala_input ]]; then
    real_scala=true
    if [[ -f $scala_input && $scala_input == *.vepk ]]; then
        scala_pkg=$scala_input
    elif [[ -d $scala_input ]]; then
        scala_pkg=$work/$dep_id.vepk
        vepk pack "$scala_input" "$scala_pkg"
    else
        echo "Expected an unpacked Scala directory or .vepk archive: $scala_input" >&2
        exit 2
    fi
    vepk validate "$scala_pkg"
else
    stub_scala=$work/stub/$dep_id
    mkdir -p "$stub_scala/bin"
    cat > "$stub_scala/plugin.json" <<JSON
{
  "schema": 2,
  "id": "$dep_id",
  "name": "Scala",
  "version": "$dep_ver",
  "target": "linux-x86_64",
  "runtime": "vedit-linux-x86_64-v1",
  "dependencies": [],
  "entrypoint": "bin/vedit-scala"
}
JSON
    cat > "$stub_scala/bin/vedit-scala" <<'SH'
#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd -P)
if [ -n "${VEDIT_PLUGIN_EXEC:-}" ]; then
    exec "$VEDIT_PLUGIN_EXEC" -- "${VEDIT_PLUGIN_EXEC%/*}/python3" -u "$here/peer.py"
fi
exec python3 -u "$here/peer.py"
SH
    cat > "$stub_scala/bin/peer.py" <<'PY'
import json
import sys

for raw in sys.stdin:
    if not raw.strip():
        continue
    msg = json.loads(raw)
    method = msg.get("method")
    if method == "initialize":
        sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": msg["id"], "result": {"protocolVersion": 1}}) + "\n")
        sys.stdout.flush()
    elif method == "shutdown":
        sys.stdout.write(json.dumps({"jsonrpc": "2.0", "id": msg["id"], "result": None}) + "\n")
        sys.stdout.flush()
        sys.exit(0)
PY
    chmod 0755 "$stub_scala/bin/vedit-scala"
    chmod 0644 "$stub_scala/bin/peer.py"
    scala_pkg=$work/$dep_id-stub.vepk
    vepk pack "$stub_scala" "$scala_pkg"
    vepk validate "$scala_pkg"
fi

# 4. Isolated --root install, dependency checks, atomic replace, and incompatible-upgrade block.
root=$work/xdg/vedit/plugins
mkdir -p "$root" "$work/home" "$work/cache" "$work/state"

reject "installing spinalhdl refused before scala $dep_ver installed" \
    vepk --root "$root" install "$spinal_pkg"
test ! -e "$root/$plugin_id"

vepk --root "$root" install "$scala_pkg"
test -f "$root/$dep_id/plugin.json"

vepk --root "$root" install "$spinal_pkg"
test -f "$root/$plugin_id/plugin.json"
test -f "$root/$plugin_id/profile.json"
reject "duplicate install rejected :: $plugin_id" vepk --root "$root" install "$spinal_pkg"
vepk --root "$root" replace "$spinal_pkg"
printf 'PASS .vepk dependency install & atomic replace :: %s -> %s\n' "$dep_id" "$plugin_id"

# Replacing scala with incompatible 2.0.0 must be rejected while spinalhdl requires 1.0.0.
scala_v2=$work/update/$dep_id
mkdir -p "$scala_v2/bin"
cat > "$scala_v2/plugin.json" <<JSON
{
  "schema": 2,
  "id": "$dep_id",
  "name": "Scala",
  "version": "2.0.0",
  "target": "linux-x86_64",
  "runtime": "vedit-linux-x86_64-v1",
  "dependencies": [],
  "entrypoint": "bin/vedit-scala"
}
JSON
printf '#!/bin/sh\nexit 0\n' > "$scala_v2/bin/vedit-scala"
chmod 0755 "$scala_v2/bin/vedit-scala"
vepk pack "$scala_v2" "$work/scala-2.0.0.vepk"
before_scala=$(sha256sum -- "$root/$dep_id/plugin.json")
reject "replacing scala with incompatible 2.0.0 blocked while spinalhdl requires 1.0.0" \
    vepk --root "$root" replace "$work/scala-2.0.0.vepk"
test "$before_scala" = "$(sha256sum -- "$root/$dep_id/plugin.json")"

# 5. Make installed plugin roots strictly read-only and verify headless offscreen VEdit startup.
chmod -R u-w "$root/$dep_id" "$root/$plugin_id"

startup_log=$work/vedit-startup.log
env -u VEDIT_PLUGIN_PATH \
    HOME="$work/home" \
    XDG_DATA_HOME="$work/xdg" \
    VEDIT_HOST_XDG_DATA_HOME="$work/xdg" \
    XDG_CACHE_HOME="$work/cache" \
    QT_QPA_PLATFORM=offscreen \
    VEDIT_NO_ENV_AUTOCAPTURE=1 \
    VEDIT_STARTUP_TRACE=1 \
    "$app/AppRun" --state-dir "$work/state" --no-session-restore --hold 1500 \
    >"$startup_log" 2>&1 || {
        cat "$startup_log" >&2
        exit 1
    }
grep -Fq 'launch-ready' "$startup_log"
scala_line=$(grep -n -E "PLUGIN loaded id=$dep_id kind=protocol( |$)" "$startup_log" | head -n 1)
spinal_line=$(grep -n -E "PLUGIN loaded id=$plugin_id kind=resources( |$)" "$startup_log" | head -n 1)
test -n "$scala_line"
test -n "$spinal_line"
(( ${spinal_line%%:*} > ${scala_line%%:*} ))
if grep -Eq 'PLUGIN (rejected|stopped)' "$startup_log"; then
    cat "$startup_log" >&2
    echo "FAIL unexpected PLUGIN rejected/stopped line during headless startup" >&2
    exit 1
fi
printf 'PASS headless VEdit startup loaded %s (protocol) before %s (resources) under read-only roots\n' "$dep_id" "$plugin_id"

# 6. If real Scala toolchain and a full SpinalHDL package were supplied, run real offline RTL generation.
if [[ $real_scala == true && -n $full_package && -x "$root/$dep_id/bin/sbt" ]]; then
    env VEDIT_PLUGIN_EXEC="$app/bin/vedit-plugin-exec" \
        bash "$project/tests/offline-spinalhdl.sh" "$root"
fi

# 7. Dependency-ordered removal checks.
chmod -R u+w "$root/$dep_id" "$root/$plugin_id"
reject "removing scala blocked while spinalhdl depends on it" \
    vepk --root "$root" remove "$dep_id"

vepk --root "$root" remove "$plugin_id"
vepk --root "$root" remove "$dep_id"
test ! -e "$root/$plugin_id"
test ! -e "$root/$dep_id"
printf 'PASS .vepk clean dependency-ordered removal\n'
