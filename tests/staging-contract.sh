#!/usr/bin/env bash
set -euo pipefail

project=$(realpath -- "$(dirname -- "${BASH_SOURCE[0]}")/..")
work=$(mktemp -d "${TMPDIR:-/tmp}/vedit-spinalhdl-staging.XXXXXX")
trap 'chmod -R u+rwX -- "${work:?}" 2>/dev/null || true; rm -rf -- "$work"' EXIT

expect_fail() {
    local desc=$1 expected_code=$2
    shift 2
    local status=0
    "$@" >"$work/cmd.out" 2>"$work/cmd.err" || status=$?
    if [[ $status -eq 0 ]]; then
        echo "FAIL $desc (unexpected success)" >&2
        exit 1
    fi
    if [[ $expected_code != any && $status -ne $expected_code ]]; then
        echo "FAIL $desc (expected exit $expected_code, got $status)" >&2
        cat "$work/cmd.err" >&2
        exit 1
    fi
    printf 'PASS %s\n' "$desc"
}

# 1. CLI guard checks.
expect_fail "build.sh rejects missing subcommand" 2 bash "$project/build.sh"
expect_fail "build.sh rejects unknown subcommand" 2 bash "$project/build.sh" bogus
expect_fail "build.sh stage rejects missing --scala" 2 \
    env -u VEDIT_SCALA_ROOT bash "$project/build.sh" stage --out "$work/out-missing-scala"
expect_fail "build.sh stage rejects missing --out" 2 \
    bash "$project/build.sh" stage --scala "$work"

# 2. Wrong Scala version & missing helper rejection.
bad_ver=$work/bad-scala-version
mkdir -p "$bad_ver/usr/lib/scala"
cat > "$bad_ver/plugin.json" <<'JSON'
{"schema":2,"id":"scala","name":"Scala","version":"2.0.0","target":"linux-x86_64","runtime":"vedit-linux-x86_64-v1","dependencies":[],"entrypoint":"bin/vedit-scala"}
JSON
printf '#!/usr/bin/env bash\nexit 0\n' > "$bad_ver/usr/lib/scala/build-sbt-extension.sh"
chmod 0755 "$bad_ver/usr/lib/scala/build-sbt-extension.sh"
expect_fail "build.sh rejects mismatched Scala dependency version (2.0.0 != 1.0.0)" any \
    bash "$project/build.sh" stage --scala "$bad_ver" --out "$work/out-bad-ver"
grep -Fq 'requires scala 1.0.0' "$work/cmd.err"

missing_helper=$work/missing-helper
mkdir -p "$missing_helper"
cat > "$missing_helper/plugin.json" <<'JSON'
{"schema":2,"id":"scala","name":"Scala","version":"1.0.0","target":"linux-x86_64","runtime":"vedit-linux-x86_64-v1","dependencies":[],"entrypoint":"bin/vedit-scala"}
JSON
expect_fail "build.sh rejects Scala root without build-sbt-extension.sh" 2 \
    bash "$project/build.sh" stage --scala "$missing_helper" --out "$work/out-no-helper"
grep -Fq 'build-sbt-extension.sh' "$work/cmd.err"

# 3. Synthetic mock Scala 1.0.0 implementing the exact build-sbt-extension.sh contract
#    (deduplication against sbt-home, compiler check, exclusion check, cache-key generation).
mock_scala=$work/mock-root/scala
mock_lib=$mock_scala/usr/lib/scala
mkdir -p \
    "$mock_lib/jdk/bin" \
    "$mock_lib/sbt/bin" \
    "$mock_lib/sbt-home/boot/shared" \
    "$mock_lib/sbt-home/coursier/common"
cat > "$mock_scala/plugin.json" <<'JSON'
{"schema":2,"id":"scala","name":"Scala","version":"1.0.0","target":"linux-x86_64","runtime":"vedit-linux-x86_64-v1","dependencies":[],"entrypoint":"bin/vedit-scala"}
JSON
printf '#!/bin/sh\nexit 0\n' > "$mock_lib/jdk/bin/java"
printf '#!/bin/sh\nexit 0\n' > "$mock_lib/sbt/bin/sbt"
chmod 0755 "$mock_lib/jdk/bin/java" "$mock_lib/sbt/bin/sbt"
printf 'shared-boot-jar-content\n' > "$mock_lib/sbt-home/boot/shared/sbt-launch.jar"
printf 'shared-coursier-artifact\n' > "$mock_lib/sbt-home/coursier/common/shared.jar"

cat > "$mock_lib/build-sbt-extension.sh" <<'HELPER'
#!/usr/bin/env bash
set -euo pipefail
provider=$(realpath -e -- "$1")
profile=$2
compiler=$3
required_jar=$4
shift 4
scala= out= input= packer=
while [ "$#" -gt 0 ]; do
  case "$1" in
    --scala) scala=$(realpath -e -- "${2:?}") ;;
    --out) out=$(realpath -m -- "${2:?}") ;;
    --seed) input=$(realpath -e -- "${2:?}") ;;
    --vepk) packer=$(realpath -e -- "${2:?}") ;;
    *) echo "Unknown option: $1" >&2; exit 2 ;;
  esac
  shift 2
done

# Contract assertions on SpinalHDL build.sh invocation.
[[ "$profile" == "spinalhdl" ]] || { echo "Bad profile: $profile" >&2; exit 1; }
[[ "$compiler" == "2.13.12" ]] || { echo "Bad compiler: $compiler" >&2; exit 1; }
[[ "$required_jar" == "spinalhdl-core_2.13-1.15.1.jar" ]] || { echo "Bad jar: $required_jar" >&2; exit 1; }
[[ -z "${VEDIT_SBT_TOOL_NAME+x}" ]] || { echo "VEDIT_SBT_TOOL_NAME must be unset" >&2; exit 1; }
grep -Fxq 'chisel*.jar' <<< "${VEDIT_SBT_EXCLUDED_FILES:-}"
grep -Fxq '*firtool*' <<< "${VEDIT_SBT_EXCLUDED_FILES:-}"

lib="$scala/usr/lib/scala"
mkdir -p -- "$out"
if [[ -e "$out/$profile" || -L "$out/$profile" ]]; then
  echo "$profile output already exists: $out/$profile" >&2
  exit 1
fi
stage=$(mktemp -d -- "$out/.$profile.XXXXXX")
trap 'rm -rf -- "${stage:?}"' EXIT

compilers=$(find "$input" -name 'scala-compiler-2.13.*.jar' -printf '%f\n' | LC_ALL=C sort -u)
if [[ "$compilers" != "scala-compiler-$compiler.jar" || -z "$(find "$input" -name "$required_jar" -print -quit)" ]]; then
  echo "$profile seed must contain $required_jar and only Scala $compiler as the project compiler" >&2
  exit 1
fi
while IFS= read -r pattern; do
  [ -n "$pattern" ] || continue
  match=$(find "$input" -iname "$pattern" -print -quit)
  if [ -n "$match" ]; then
    echo "$profile seed contains an unrelated artifact: $match" >&2
    exit 1
  fi
done <<< "${VEDIT_SBT_EXCLUDED_FILES:-}"

plugin="$stage/$profile"
mkdir -p -- "$plugin/seed"
install -m 0644 "$provider/"{plugin.json,profile.json,LICENSE,NOTICE.txt} "$plugin/"
cp -a -- "$provider/example" "$provider/licenses" "$plugin/"
common="$plugin/common-files.sha256"
: > "$common"
(
  cd -- "$input"
  for tree in boot coursier ivy global; do
    [ -d "$tree" ] || continue
    find "$tree" -type f ! -name '*.log' ! -name '*.lock' -print0
  done | LC_ALL=C sort -z | while IFS= read -r -d '' file; do
    if [[ -f "$lib/sbt-home/$file" ]] && cmp -s -- "$file" "$lib/sbt-home/$file"; then
      sha256sum -- "$file" >> "$common"
    else
      cp --parents --preserve=mode --reflink=auto -- "$file" "$plugin/seed/"
    fi
  done
)
(
  cd -- "$plugin"
  find . -type f -print0 | LC_ALL=C sort -z | xargs -0 sha256sum | sha256sum | cut -c1-16
) > "$stage/cache-key"
install -m 0644 "$stage/cache-key" "$plugin/cache-key"
chmod -R a+rX -- "$plugin"
if [ -n "$packer" ]; then
  "$packer" pack "$plugin" "$out/$profile.vepk"
fi
mv -T -- "$plugin" "$out/$profile"
printf 'STAGED id=%s root=%s bytes=%s common-files=%s\n' "$profile" "$out/$profile" "$(du -sb "$out/$profile" | cut -f1)" "$(wc -l < "$out/$profile/common-files.sha256")"
HELPER
chmod 0755 "$mock_lib/build-sbt-extension.sh"

# Create a valid synthetic SpinalHDL prewarm seed (2 shared files + 3 SpinalHDL-specific files + ignored .log/.lock).
good_seed=$work/good-seed
mkdir -p "$good_seed/boot/shared" "$good_seed/coursier/common" "$good_seed/coursier/spinal"
printf 'shared-boot-jar-content\n' > "$good_seed/boot/shared/sbt-launch.jar"
printf 'shared-coursier-artifact\n' > "$good_seed/coursier/common/shared.jar"
printf 'scala-2.13.12-compiler\n' > "$good_seed/coursier/spinal/scala-compiler-2.13.12.jar"
printf 'spinalhdl-core-1.15.1\n' > "$good_seed/coursier/spinal/spinalhdl-core_2.13-1.15.1.jar"
printf 'spinalhdl-lib-1.15.1\n' > "$good_seed/coursier/spinal/spinalhdl-lib_2.13-1.15.1.jar"
printf 'transient-log\n' > "$good_seed/coursier/spinal/prewarm.log"
printf 'transient-lock\n' > "$good_seed/boot/sbt.boot.lock"

# 3a. Stage via `build.sh stage` with unpacked Scala root.
out1=$work/stage-1
bash "$project/build.sh" stage --scala "$mock_scala" --seed "$good_seed" --out "$out1" >"$work/stage1.log"
grep -Fq 'STAGED id=spinalhdl' "$work/stage1.log"
grep -Fq 'common-files=2' "$work/stage1.log"

staged=$out1/spinalhdl
cmp "$project/plugin/plugin.json" "$staged/plugin.json"
cmp "$project/plugin/profile.json" "$staged/profile.json"
cmp "$project/LICENSE" "$staged/LICENSE"
cmp "$project/plugin/NOTICE.txt" "$staged/NOTICE.txt"
cmp "$project/plugin/licenses/SpinalHDL-LGPL-3.0.txt" "$staged/licenses/SpinalHDL-LGPL-3.0.txt"
cmp "$project/plugin/licenses/GPL-3.0.txt" "$staged/licenses/GPL-3.0.txt"
diff -qr "$project/plugin/example" "$staged/example"

# Verify deduplication: shared files listed & verified in common-files.sha256, omitted from seed/.
(cd "$mock_lib/sbt-home" && sha256sum --check --strict --quiet "$staged/common-files.sha256")
test ! -e "$staged/seed/boot/shared/sbt-launch.jar"
test ! -e "$staged/seed/coursier/common/shared.jar"
test -f "$staged/seed/coursier/spinal/scala-compiler-2.13.12.jar"
test -f "$staged/seed/coursier/spinal/spinalhdl-core_2.13-1.15.1.jar"
test -f "$staged/seed/coursier/spinal/spinalhdl-lib_2.13-1.15.1.jar"
test ! -e "$staged/seed/coursier/spinal/prewarm.log"
test ! -e "$staged/seed/boot/sbt.boot.lock"
grep -Eq '^[0-9a-f]{16}$' "$staged/cache-key"
printf 'PASS build.sh stage deduplication, LICENSE injection & cache-key\n'

# Existing output directory must not be overwritten.
expect_fail "build.sh stage refuses to overwrite existing output" 1 \
    bash "$project/build.sh" stage --scala "$mock_scala" --seed "$good_seed" --out "$out1"

# 3b. Upstream-compatible direct invocation (`build.sh --scala ... --out ...`) with a .vepk Scala archive.
mock_vepk=$work/vedit-scala-1.0.0-linux-x86_64.vepk
tar -cJf "$mock_vepk" -C "$work/mock-root" scala
out2=$work/stage-2
bash "$project/build.sh" --scala "$mock_vepk" --seed "$good_seed" --out "$out2" >"$work/stage2.log"
grep -Fq 'STAGED id=spinalhdl' "$work/stage2.log"
cmp "$staged/cache-key" "$out2/spinalhdl/cache-key"
cmp "$staged/common-files.sha256" "$out2/spinalhdl/common-files.sha256"
printf 'PASS upstream-compatible flags & .vepk Scala archive extraction (deterministic cache-key)\n'

# 4. Seed contamination & wrong compiler rejection.
chisel_seed=$work/chisel-seed
cp -a "$good_seed" "$chisel_seed"
printf 'foreign\n' > "$chisel_seed/coursier/spinal/chisel_2.13-7.16.0.jar"
expect_fail "build.sh rejects seed contaminated with chisel*.jar" 1 \
    bash "$project/build.sh" stage --scala "$mock_scala" --seed "$chisel_seed" --out "$work/out-chisel"

firtool_seed=$work/firtool-seed
cp -a "$good_seed" "$firtool_seed"
printf 'foreign\n' > "$firtool_seed/coursier/spinal/firtool"
expect_fail "build.sh rejects seed contaminated with *firtool*" 1 \
    bash "$project/build.sh" stage --scala "$mock_scala" --seed "$firtool_seed" --out "$work/out-firtool"

wrong_scala_seed=$work/wrong-scala-seed
cp -a "$good_seed" "$wrong_scala_seed"
printf 'wrong\n' > "$wrong_scala_seed/coursier/spinal/scala-compiler-2.13.18.jar"
expect_fail "build.sh rejects seed containing non-2.13.12 scala-compiler jar" 1 \
    bash "$project/build.sh" stage --scala "$mock_scala" --seed "$wrong_scala_seed" --out "$work/out-compiler"

printf 'PASS STAGING CONTRACT (CLI guards, dedup, .vepk input, contamination checks)\n'
