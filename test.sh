#!/usr/bin/env bash
set -euo pipefail

project=$(realpath -- "$(dirname -- "${BASH_SOURCE[0]}")")
if [[ $(uname -s)-$(uname -m) != Linux-x86_64 ]]; then
    echo "VEdit SpinalHDL plugin tests require Linux x86_64" >&2
    exit 2
fi

editor=""
scala=""
seed=""
package=""

usage() {
    cat >&2 <<'EOF'
Usage: test.sh [OPTIONS]
  --editor PATH    Run Stage 5: .vepk packaging, dependency lifecycle & headless VEdit startup
                   using an executable VEdit AppImage or extracted AppDir
  --scala PATH     Real VEdit Scala 1.0.0 unpacked root or .vepk archive
                   (with --editor: exercises real Scala dependency & protocol peer;
                    with --seed: builds full offline spinalhdl.vepk and runs offline RTL check)
  --seed PATH      With --editor and --scala, build full offline spinalhdl.vepk from a prewarmed
                   SpinalHDL cache and verify real offline Counter.v RTL generation
  --package PATH   With --editor, verify an already-built spinalhdl.vepk archive
EOF
    exit 2
}

while [[ $# -gt 0 ]]; do
    case "$1" in
        --editor|--appdir)
            [[ $# -ge 2 ]] || usage
            editor=$(realpath -e -- "$2")
            shift 2
            ;;
        --scala)
            [[ $# -ge 2 ]] || usage
            scala=$(realpath -e -- "$2")
            shift 2
            ;;
        --seed)
            [[ $# -ge 2 ]] || usage
            seed=$(realpath -e -- "$2")
            shift 2
            ;;
        --package)
            [[ $# -ge 2 ]] || usage
            package=$(realpath -e -- "$2")
            shift 2
            ;;
        -h|--help)
            usage
            ;;
        *)
            usage
            ;;
    esac
done

if [[ -n $seed && ( -z $editor || -z $scala ) ]]; then
    echo "--seed requires both --editor and --scala" >&2
    exit 2
fi
if [[ -n $package && -z $editor ]]; then
    echo "--package requires --editor" >&2
    exit 2
fi
if [[ -n $seed && -n $package ]]; then
    echo "--seed and --package are mutually exclusive" >&2
    exit 2
fi

total=4
if [[ -n $editor ]]; then
    total=5
fi

section() {
    printf '\n==> [%s/%s] %s\n' "$1" "$total" "$2"
}

section 1 "Python bytecode and shell syntax checks"
pycache_tmp=$(mktemp -d "${TMPDIR:-/tmp}/vedit-spinalhdl-pycache.XXXXXXXX")
trap 'rm -rf -- "${pycache_tmp:?}"' EXIT
PYTHONPYCACHEPREFIX="$pycache_tmp" python3 -m py_compile \
    "$project/check.py" \
    "$project/tests/test_catalog_and_manifest.py" \
    "$project/tests/test_spinalhdl_profile.py"
bash -n \
    "$project/build.sh" \
    "$project/test.sh" \
    "$project/scripts/versions.env" \
    "$project/tests/staging-contract.sh" \
    "$project/tests/offline-spinalhdl.sh" \
    "$project/tests/vepk-lifecycle-test.sh"
echo "PASS Python & Bash syntax checks"

section 2 "Protocol catalog, docs sync, Schema 2 manifest, profile.json & version pins"
python3 -B -m unittest "$project/tests/test_catalog_and_manifest.py" -v

section 3 "SpinalHDL profile contract, sbt auto-detection & containment tests"
extra_env=()
if [[ -n $scala && -d $scala ]]; then
    if [[ -x "$scala/usr/lib/scala/profile-config" ]]; then
        extra_env+=(VEDIT_SCALA_PROFILE_CONFIG="$scala/usr/lib/scala/profile-config")
    fi
    if [[ -x "$scala/bin/vedit-scala" ]]; then
        extra_env+=(VEDIT_SCALA_PEER="$scala/bin/vedit-scala")
    fi
fi
env "${extra_env[@]}" python3 -B -m unittest "$project/tests/test_spinalhdl_profile.py" -v

section 4 "build.sh CLI guards, Scala extension contract & synthetic staging deduplication"
bash "$project/tests/staging-contract.sh"

if [[ -n $editor ]]; then
    section 5 ".vepk packaging, dependency lifecycle, and headless VEdit host verification"
    lifecycle_args=("$editor")
    if [[ -n $scala ]]; then
        lifecycle_args+=(--scala "$scala")
    fi
    if [[ -n $seed ]]; then
        bash "$project/build.sh" pack "$editor" --scala "$scala" --seed "$seed"
        lifecycle_args+=(--package "$project/dist/packages/spinalhdl.vepk")
    elif [[ -n $package ]]; then
        lifecycle_args+=(--package "$package")
    fi
    bash "$project/tests/vepk-lifecycle-test.sh" "${lifecycle_args[@]}"
fi

printf '\nALL VEDIT-SPINALHDL SELF-TESTS PASSED (%s/%s)\n' "$total" "$total"
