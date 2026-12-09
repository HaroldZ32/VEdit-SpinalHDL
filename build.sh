#!/usr/bin/env bash
set -euo pipefail

project=$(realpath -- "$(dirname -- "${BASH_SOURCE[0]}")")
if [[ $(uname -s)-$(uname -m) != Linux-x86_64 ]]; then
  echo "VEdit SpinalHDL plugin build requires Linux x86_64" >&2
  exit 2
fi

cleanup_dirs=()
cleanup() {
  local dir
  for dir in "${cleanup_dirs[@]}"; do
    if [[ -n $dir && -e $dir ]]; then
      chmod -R u+rwX -- "$dir" 2>/dev/null || true
      rm -rf -- "$dir"
    fi
  done
}
trap cleanup EXIT

usage() {
  cat >&2 <<'EOF'
Usage:
  build.sh check
      Verify Protocol v1 catalog/docs sync, Schema 2 manifest, profile.json, and sbt profile rules
  build.sh stage --scala SCALA_ROOT_OR_VEPK --out DIR [--seed PREWARM_DIR] [--vepk PACKER]
  build.sh --scala SCALA_ROOT_OR_VEPK --out DIR [--seed PREWARM_DIR] [--vepk PACKER]
      Stage complete offline SpinalHDL plugin directory into DIR/spinalhdl
      (and DIR/spinalhdl.vepk if --vepk is set) using Scala's build-sbt-extension.sh
  build.sh pack EDITOR [--scala SCALA_ROOT_OR_VEPK] [--seed PREWARM_DIR] [--staged DIR] [--out DIR]
      Stage (unless --staged is supplied) and pack + validate spinalhdl.vepk using a VEdit AppImage or AppDir

Environment defaults:
  VEDIT_SCALA_ROOT      Default path for --scala (unpacked VEdit Scala 1.0.0 directory or .vepk)
  VEDIT_SPINALHDL_SEED  Default path for --seed (existing prewarmed SpinalHDL sbt cache)
EOF
  exit 2
}

read_manifest_info() {
  python3 - "$project/plugin/plugin.json" <<'PY'
import json
import re
import sys

id_re = re.compile(r"\A[a-z0-9][a-z0-9_-]{0,127}\Z")
ver_re = re.compile(r"\A(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\.(0|[1-9][0-9]{0,8})\Z")

with open(sys.argv[1], encoding="utf-8") as handle:
    data = json.load(handle)

plugin_id = data.get("id")
plugin_version = data.get("version")
deps = data.get("dependencies")
if not isinstance(plugin_id, str) or not id_re.fullmatch(plugin_id):
    sys.exit("Invalid id in plugin/plugin.json")
if not isinstance(plugin_version, str) or not ver_re.fullmatch(plugin_version):
    sys.exit("Invalid version in plugin/plugin.json")
if not isinstance(deps, list) or len(deps) != 1 or not isinstance(deps[0], dict):
    sys.exit("Expected exactly one declared Scala dependency in plugin/plugin.json")
dep_id = deps[0].get("id")
dep_ver = deps[0].get("version")
if not isinstance(dep_id, str) or not id_re.fullmatch(dep_id):
    sys.exit("Invalid dependency id in plugin/plugin.json")
if not isinstance(dep_ver, str) or not ver_re.fullmatch(dep_ver):
    sys.exit("Invalid dependency version in plugin/plugin.json")

print(f"{plugin_id}\t{plugin_version}\t{dep_id}\t{dep_ver}")
PY
}

validate_scala_manifest() {
  local scala_manifest=$1 expected_id=$2 expected_version=$3
  python3 - "$scala_manifest" "$expected_id" "$expected_version" <<'PY'
import json
import sys

manifest_path, expected_id, expected_version = sys.argv[1:4]
try:
    with open(manifest_path, encoding="utf-8") as handle:
        data = json.load(handle)
except OSError as exc:
    sys.exit(f"Cannot read Scala plugin manifest {manifest_path}: {exc}")
except json.JSONDecodeError as exc:
    sys.exit(f"Invalid Scala plugin manifest {manifest_path}: {exc}")

actual_id = data.get("id")
actual_version = data.get("version")
if actual_id != expected_id or actual_version != expected_version:
    sys.exit(
        f"SpinalHDL requires {expected_id} {expected_version}, "
        f"but --scala points to {actual_id!r} {actual_version!r} ({manifest_path})"
    )
PY
}

resolved_scala_root=""
resolve_scala_root() {
  local raw=$1 expected_id=$2 expected_version=$3
  local resolved root
  resolved_scala_root=""

  if [[ -z $raw ]]; then
    echo "Pass --scala <unpacked VEdit Scala ${expected_version} plugin root or .vepk> (or set VEDIT_SCALA_ROOT)" >&2
    exit 2
  fi
  resolved=$(realpath -e -- "$raw")

  if [[ -d $resolved ]]; then
    root=$resolved
  elif [[ -f $resolved && $resolved == *.vepk ]]; then
    local extract_dir
    extract_dir=$(mktemp -d "${TMPDIR:-/tmp}/vedit-spinalhdl-scala.XXXXXX")
    cleanup_dirs+=("$extract_dir")
    tar --extract --xz --file "$resolved" --directory "$extract_dir" \
      --no-same-owner --no-same-permissions
    root="$extract_dir/$expected_id"
  else
    echo "Expected an unpacked VEdit Scala ${expected_version} directory or .vepk archive: $raw" >&2
    exit 2
  fi

  if [[ ! -f "$root/plugin.json" ]]; then
    echo "Scala plugin root is missing plugin.json: $root" >&2
    exit 2
  fi
  validate_scala_manifest "$root/plugin.json" "$expected_id" "$expected_version"

  local helper="$root/usr/lib/scala/build-sbt-extension.sh"
  if [[ ! -x $helper ]]; then
    echo "Scala plugin root is missing executable usr/lib/scala/build-sbt-extension.sh: $root" >&2
    exit 2
  fi
  resolved_scala_root=$root
}

stage_plugin() {
  # shellcheck source=scripts/versions.env
  source "$project/scripts/versions.env"

  local scala=${VEDIT_SCALA_ROOT:-}
  local out=""
  local seed=${VEDIT_SPINALHDL_SEED:-}
  local packer=""

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --scala)
        [[ $# -ge 2 ]] || usage
        scala=$2
        shift 2
        ;;
      --out)
        [[ $# -ge 2 ]] || usage
        out=$(realpath -m -- "$2")
        shift 2
        ;;
      --seed)
        [[ $# -ge 2 ]] || usage
        seed=$(realpath -e -- "$2")
        shift 2
        ;;
      --vepk)
        [[ $# -ge 2 ]] || usage
        packer=$(realpath -e -- "$2")
        shift 2
        ;;
      *)
        echo "Unknown SpinalHDL build option: $1" >&2
        exit 2
        ;;
    esac
  done

  if [[ -z $out || $out == / ]]; then
    echo "Usage: $0 stage --scala <Scala plugin root or .vepk> --out <directory> [--seed <prepared cache>] [--vepk <packer>]" >&2
    exit 2
  fi

  local plugin_id plugin_version dep_id dep_ver
  IFS=$'\t' read -r plugin_id plugin_version dep_id dep_ver < <(read_manifest_info)
  : "$plugin_version"

  resolve_scala_root "$scala" "$dep_id" "$dep_ver"
  local scala_root=$resolved_scala_root
  local helper="$scala_root/usr/lib/scala/build-sbt-extension.sh"

  # Assemble provider source directory combining plugin/ with the single-source root LICENSE.
  local provider_scratch
  provider_scratch=$(mktemp -d "${TMPDIR:-/tmp}/vedit-spinalhdl-provider.XXXXXX")
  cleanup_dirs+=("$provider_scratch")
  cp -a -- "$project/plugin/." "$provider_scratch/"
  install -m 0644 "$project/LICENSE" "$provider_scratch/LICENSE"

  local -a forward_args=(--scala "$scala_root" --out "$out")
  if [[ -n $seed ]]; then
    forward_args+=(--seed "$seed")
  fi
  if [[ -n $packer ]]; then
    forward_args+=(--vepk "$packer")
  fi

  export VEDIT_SBT_EXCLUDED_FILES=$'chisel*.jar\n*firtool*'
  unset VEDIT_SBT_TOOL_NAME
  bash "$helper" "$provider_scratch" "$plugin_id" "$SPINALHDL_SCALA_VERSION" "$SPINALHDL_REQUIRED_JAR" "${forward_args[@]}"
}

pack_plugin() {
  [[ $# -ge 1 ]] || usage
  local editor
  editor=$(realpath -e -- "$1")
  shift

  local -a launch
  if [[ -d $editor && -x $editor/AppRun ]]; then
    launch=("$editor/AppRun")
  elif [[ -f $editor && -x $editor ]]; then
    launch=("$editor" --appimage-extract-and-run)
  else
    echo "Expected an executable AppImage or an AppDir: $editor" >&2
    exit 2
  fi

  local scala=${VEDIT_SCALA_ROOT:-}
  local seed=${VEDIT_SPINALHDL_SEED:-}
  local staged=""
  local out_dir="$project/dist/packages"

  while [[ $# -gt 0 ]]; do
    case "$1" in
      --scala)
        [[ $# -ge 2 ]] || usage
        scala=$2
        shift 2
        ;;
      --seed)
        [[ $# -ge 2 ]] || usage
        seed=$(realpath -e -- "$2")
        shift 2
        ;;
      --staged)
        [[ $# -ge 2 ]] || usage
        staged=$(realpath -e -- "$2")
        shift 2
        ;;
      --out)
        [[ $# -ge 2 ]] || usage
        out_dir=$(realpath -m -- "$2")
        shift 2
        ;;
      *)
        echo "Unknown pack option: $1" >&2
        exit 2
        ;;
    esac
  done

  local plugin_id _ver _dep_id _dep_ver
  IFS=$'\t' read -r plugin_id _ver _dep_id _dep_ver < <(read_manifest_info)

  if [[ -z $staged ]]; then
    local stage_parent="$project/dist/stage"
    mkdir -p -- "$stage_parent"
    if [[ -e "$stage_parent/$plugin_id" || -L "$stage_parent/$plugin_id" ]]; then
      chmod -R u+rwX -- "$stage_parent/$plugin_id" 2>/dev/null || true
      rm -rf -- "$stage_parent/$plugin_id"
    fi
    local -a stage_args=(--out "$stage_parent")
    if [[ -n $scala ]]; then
      stage_args+=(--scala "$scala")
    fi
    if [[ -n $seed ]]; then
      stage_args+=(--seed "$seed")
    fi
    stage_plugin "${stage_args[@]}"
    staged="$stage_parent/$plugin_id"
  fi

  if [[ ! -f "$staged/plugin.json" || ! -f "$staged/profile.json" ]]; then
    echo "Staged directory is missing plugin.json or profile.json: $staged" >&2
    exit 2
  fi

  mkdir -p -- "$out_dir"
  local package="$out_dir/$plugin_id.vepk"
  "${launch[@]}" --vepk pack "$staged" "$package"
  "${launch[@]}" --vepk validate "$package"
  printf 'Package: %s\n' "$package"
}

if [[ $# -eq 0 ]]; then
  usage
fi

case "$1" in
  check)
    [[ $# -eq 1 ]] || usage
    python3 -B -m unittest "$project/tests/test_catalog_and_manifest.py" -v
    python3 -B -m unittest "$project/tests/test_spinalhdl_profile.py" -v
    ;;
  stage)
    shift
    stage_plugin "$@"
    ;;
  pack)
    shift
    pack_plugin "$@"
    ;;
  --*)
    # Upstream-compatible direct invocation matching VEdit plugins/spinalhdl/build.sh
    stage_plugin "$@"
    ;;
  -h|--help)
    usage
    ;;
  *)
    usage
    ;;
esac
