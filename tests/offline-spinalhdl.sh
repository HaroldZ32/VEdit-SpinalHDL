#!/usr/bin/env bash
set -euo pipefail

if [[ $# -ne 1 ]]; then
    echo "Usage: $0 INSTALLED_PLUGIN_ROOT" >&2
    exit 2
fi

root=$(realpath -e -- "$1")
scala="$root/scala"
spinal="$root/spinalhdl"

test -x "$scala/bin/sbt"
test -x "$scala/bin/scala-example"
test -x "$scala/bin/vedit-scala"
test -x "$scala/usr/lib/scala/profile-config"
test -f "$spinal/plugin.json"
test -f "$spinal/profile.json"

work=$(mktemp -d "${TMPDIR:-/tmp}/vedit-spinalhdl-offline.XXXXXX")
trap 'chmod -R u+rwX -- "${work:?}" 2>/dev/null || true; rm -rf -- "$work"' EXIT
export HOME="$work/home"
export XDG_CACHE_HOME="$work/cache"
export XDG_CONFIG_HOME="$work/config"
export JDK_JAVA_OPTIONS="${JDK_JAVA_OPTIONS:--XX:ActiveProcessorCount=2 -XX:+UseSerialGC -Xms32m -Xmx384m}"
mkdir -p -- "$HOME"

# 1. Verify profile-config accepts the installed read-only spinalhdl profile.
run_native() {
    if [[ -n ${VEDIT_PLUGIN_EXEC:-} ]]; then
        "$VEDIT_PLUGIN_EXEC" -- "$@"
    else
        "$@"
    fi
}

cfg_out=$(run_native "$scala/usr/lib/scala/profile-config" spinalhdl "$spinal" "$spinal/profile.json")
[[ $(printf '%s\n' "$cfg_out" | tail -n 1) == "ok" ]] || {
    echo "FAIL profile-config did not return ok for $spinal" >&2
    printf '%s\n' "$cfg_out" >&2
    exit 1
}
printf 'PASS profile-config validated installed spinalhdl root\n'

# 2. Verify vedit-scala peer auto-detects spinalhdl via resource.list for spinalhdl/example.
example_copy=$work/example-detect
cp -a -- "$spinal/example" "$example_copy"
chmod -R u+rwX -- "$example_copy"
python3 - "$scala" "$spinal" "$example_copy" "${VEDIT_PLUGIN_EXEC:-}" <<'PY'
import json
import subprocess
import sys
from pathlib import Path

scala_root = Path(sys.argv[1]).resolve()
spinal_root = Path(sys.argv[2]).resolve()
project_dir = Path(sys.argv[3]).resolve()
plugin_exec = sys.argv[4]

cmd = [plugin_exec, "--", str(scala_root / "bin/vedit-scala")] if plugin_exec else [str(scala_root / "bin/vedit-scala")]
proc = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, encoding="utf-8")
assert proc.stdin is not None and proc.stdout is not None

def send(obj):
    proc.stdin.write(json.dumps(obj, separators=(",", ":")) + "\n")
    proc.stdin.flush()

def recv():
    line = proc.stdout.readline()
    assert line, "unexpected EOF from vedit-scala"
    return json.loads(line)

try:
    send({"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {"protocolVersion": 1, "pluginId": "scala", "pluginRoot": str(scala_root)}})
    for _ in range(2):
        req = recv()
        assert req["method"] == "command.register"
        send({"jsonrpc": "2.0", "id": req["id"], "result": None})
    assert recv() == {"jsonrpc": "2.0", "id": 1, "result": {"protocolVersion": 1}}

    send({"jsonrpc": "2.0", "method": "command.invoked", "params": {"id": "run"}})
    ctx_req = recv()
    assert ctx_req["method"] == "editor.context"
    send({"jsonrpc": "2.0", "id": ctx_req["id"], "result": {"projectRoot": str(project_dir), "activePath": None}})

    res_req = recv()
    assert res_req["method"] == "resource.list" and res_req["params"] == {"key": "scala.profile"}
    send({
        "jsonrpc": "2.0",
        "id": res_req["id"],
        "result": {"resources": [{"pluginId": "spinalhdl", "pluginRoot": str(spinal_root), "path": str(spinal_root / "profile.json")}]},
    })

    for expected in ("Using offline profile spinalhdl.", "Running sbt offline."):
        out_req = recv()
        assert out_req["method"] == "output.append" and expected in out_req["params"]["text"], out_req
        send({"jsonrpc": "2.0", "id": out_req["id"], "result": None})

    run_req = recv()
    assert run_req["method"] == "tool.run"
    env = run_req["params"]["env"]
    assert env["VEDIT_SCALA_SBT_PROFILE"] == "spinalhdl", env
    assert env["VEDIT_SCALA_PROFILE_ROOT"] == str(spinal_root), env
    assert env["VEDIT_SCALA_PROFILE_DESCRIPTOR"] == str(spinal_root / "profile.json"), env
    send({"jsonrpc": "2.0", "id": run_req["id"], "result": {"id": "run-1"}})
    send({"jsonrpc": "2.0", "method": "tool.exited", "params": {"id": "run-1", "status": "exited", "exitCode": 0}})
    done = recv()
    assert done["method"] == "output.append"
    send({"jsonrpc": "2.0", "id": done["id"], "result": None})

    send({"jsonrpc": "2.0", "id": "bye", "method": "shutdown", "params": {}})
    assert recv() == {"jsonrpc": "2.0", "id": "bye", "result": None}
    assert proc.wait(timeout=5) == 0
finally:
    if proc.poll() is None:
        proc.kill()
        proc.wait(timeout=5)
PY
printf 'PASS vedit-scala protocol peer auto-detected installed spinalhdl profile\n'

# 3. Execute bundled SpinalHDL Counter example completely offline and assert Verilog output & cache isolation.
VEDIT_SCALA_SBT_PROFILE=spinalhdl \
VEDIT_SCALA_PROFILE_ROOT="$spinal" \
VEDIT_SCALA_WORKDIR="$work/examples" \
    "$scala/bin/scala-example" spinalhdl | tee "$work/spinalhdl.log"

grep -Fq 'SPINALHDL-OK width=8' "$work/spinalhdl.log"

rtl_path=$(find "$work/examples" -path '*/spinalhdl.*/rtl/Counter.v' -type f -print -quit)
test -s "$rtl_path"
grep -Eq '(^|[[:space:]])module[[:space:]]+Counter' "$rtl_path"

profile_cache=$(find "$XDG_CACHE_HOME" -type d -path '*/sbt/profiles/spinalhdl' -print -quit)
test -n "$profile_cache"
test -z "$(find "$profile_cache" \( -iname 'chisel*.jar' -o -iname '*firtool*' \) -print -quit)"
compilers=$(find "$profile_cache" -name 'scala-compiler-2.13.*.jar' -printf '%f\n' | LC_ALL=C sort -u)
if [[ $compilers != "scala-compiler-2.13.12.jar" ]]; then
    echo "FAIL unexpected Scala compilers in spinalhdl cache: $compilers" >&2
    exit 1
fi

printf 'OFFLINE RTL id=spinalhdl %s\n' "$(sha256sum "$rtl_path")"
printf 'OFFLINE PASS id=spinalhdl\n'
