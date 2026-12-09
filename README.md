# VEdit SpinalHDL Plugin (`VEdit-SpinalHDL`)

English | [简体中文](README-CN.md)

The standalone **Linux x86_64 SpinalHDL offline profile sub-plugin** (`id: "spinalhdl"`, `version: "1.0.0"`) for **VEdit**, extending **[VEdit-Scala](../VEdit-Scala)** (`id: "scala"`, `version: "1.0.0"`) through **Manifest Schema 2** (`contributions.scala.profile`) and **VEdit Plugin Protocol v1** (`resource.list`).

As a **contribution-only resource plugin** (`kind=resources`), `VEdit-SpinalHDL` carries no separate entrypoint executable and does not duplicate the JDK or `sbt` launcher. Instead, it plugs into `VEdit-Scala`'s offline `sbt` runtime, ships a deduplicated **SpinalHDL 1.15.1 + Scala 2.13.12** Maven/Coursier cache delta (`seed/` + SHA-256-verified `common-files.sha256`), provides an offline 8-bit `Counter` Verilog generator example, and includes a fast native self-test suite with zero Docker dependency.

---

## Features & Pinned Offline Stack

### What `VEdit-SpinalHDL` Provides in VEdit

- **Seamless Integration with `VEdit-Scala`**: Installed alongside `scala` `1.0.0`, VEdit activates `scala` (`kind=protocol`) first and then `spinalhdl` (`kind=resources`). When you trigger **Project → Run Scala Project** (`plugin.scala.run`), `vedit-scala` discovers this plugin via `resource.list({"key": "scala.profile"})`.
- **Automatic SpinalHDL Project Detection**: Scans root `build.sbt` quoted string literals (ignoring `//` line comments, nested `/* ... */` block comments, and `"""..."""` multiline strings). Whenever `"com.github.spinalhdl"` is present and no other profile conflicts, `VEdit-Scala` automatically switches to the `spinalhdl` offline profile.
- **Explicit Override via `.vedit-scala-profile`**: For multi-file sbt builds or when multiple HDL profiles match, placing `spinalhdl` in `<project-root>/.vedit-scala-profile` pins the SpinalHDL profile explicitly.
- **Deduplicated, Isolated Offline Cache**:
  - Files identical to `VEdit-Scala`'s base `usr/lib/scala/sbt-home` are recorded in `common-files.sha256` (verified by SHA-256 on cache seeding) rather than duplicated inside `spinalhdl.vepk`.
  - Runtime caches are materialized atomically in an isolated per-profile directory:
    `${XDG_CACHE_HOME:-$HOME/.cache}/vedit/scala/<scala-cache-key>/sbt/profiles/spinalhdl/<spinalhdl-cache-key>/`.
  - Enforces strict stack isolation: only `scala-compiler-2.13.12.jar` is permitted in the SpinalHDL seed, and unrelated HDL artifacts (`chisel*.jar`, `*firtool*`) are rejected at build and test time.
- **Read-Only `pluginRoot` & CentOS 7 Compatibility**: Works with strictly read-only installed package directories and inherits `VEdit-Scala`'s Eclipse Temurin JDK 21 + `$VEDIT_PLUGIN_EXEC` runtime compatibility (glibc 2.17+).
- **Bundled Offline Example**: Includes `plugin/example/`, an sbt `1.13.1` / Scala `2.13.12` / SpinalHDL `1.15.1` `Counter` design that generates `rtl/Counter.v` completely offline and prints `SPINALHDL-OK width=8`.

### Pinned Stack (`scripts/versions.env`)

| Component | Pinned Version / Coordinate | Notes |
| --- | --- | --- |
| Parent Plugin Dependency | `scala` `1.0.0` (`VEdit-Scala`) | Exact Schema 2 dependency; provides JDK 21, `sbt 1.13.1`, `vedit-scala`, and `build-sbt-extension.sh` |
| SpinalHDL Core | `com.github.spinalhdl:spinalhdl-core_2.13:1.15.1` | Required jar `spinalhdl-core_2.13-1.15.1.jar`; LGPL-3.0 |
| SpinalHDL Lib | `com.github.spinalhdl:spinalhdl-lib_2.13:1.15.1` | Standard hardware component library; LGPL-3.0 |
| Project Scala Compiler | `2.13.12` | Isolated from Scala base / Chisel (`2.13.18`) |
| `sbt` Launcher | `1.13.1` | Shared from `VEdit-Scala`; `plugin/example/project/build.properties` pins `sbt.version=1.13.1` |
| Upstream SpinalHDL Commit | `29acb00d94a438b959655fc7db981ac734c2d27c` | Source reference recorded in `plugin/NOTICE.txt` |

### Scope & Known Boundaries

- **Requires `VEdit-Scala` `1.0.0`**: VEdit refuses to install `spinalhdl` before `scala` `1.0.0` is installed, blocks removing `scala` while `spinalhdl` is installed, and blocks replacing `scala` with an incompatible version (e.g., `2.0.0`).
- **Syntax highlighting & Verilog tooling**: `.scala`/`.sbt` highlighting and Verilog/SystemVerilog linting (`verible`, `slang`, `slang-server`) for generated RTL are built into VEdit core.
- **Extra Maven dependencies**: The prewarmed offline cache covers `spinalhdl-core` `1.15.1`, `spinalhdl-lib` `1.15.1`, Scala `2.13.12`, and `sbt 1.13.1`. Projects adding third-party Maven libraries require those artifacts to be pre-cached or built with network access.
- **No separate native tool binary**: Unlike Chisel (which bundles `firtool`), SpinalHDL generates Verilog directly on the JVM, so `profile.json` intentionally omits `tool`.

---

## Repository Layout

```text
VEdit-SpinalHDL/
├── plugin/                                   # Package source files staged into spinalhdl.vepk
│   ├── plugin.json                           # Manifest Schema 2 (id: "spinalhdl", depends on scala 1.0.0, contributes scala.profile)
│   ├── profile.json                          # Scala sbt profile descriptor v1 (detect: ["com.github.spinalhdl"])
│   ├── NOTICE.txt                            # SpinalHDL 1.15.1 LGPL-3.0 & source reference notice
│   ├── licenses/
│   │   ├── GPL-3.0.txt                       # GNU GPL v3 (referenced by LGPL-3.0)
│   │   └── SpinalHDL-LGPL-3.0.txt            # GNU LGPL v3 (SpinalHDL license)
│   └── example/                              # Offline SpinalHDL 1.15.1 / Scala 2.13.12 Counter example
│       ├── build.sbt
│       ├── project/build.properties
│       └── src/main/scala/CounterMain.scala
├── scripts/
│   └── versions.env                          # Pinned SpinalHDL, Scala, sbt, dependency & commit coordinates
├── protocol/
│   └── v1.json                               # Canonical upstream VEdit Plugin Protocol v1 catalog & JSON Schema
├── docs/                                     # Upstream VEdit protocol, development & package references
│   ├── PLUGIN_PROTOCOL.md
│   ├── PLUGIN_DEVELOPMENT.md
│   └── PLUGIN_PACKAGE.md
├── check.py                                  # Upstream VEdit protocol conformance checker (catalog/--docs)
├── build.sh                                  # Unified CLI: check / stage / pack (and upstream --scala/--out compat)
├── test.sh                                   # One-command self-project test runner
├── tests/
│   ├── test_catalog_and_manifest.py          # Catalog invariants, docs sync, Schema 2 manifest, profile.json & pins
│   ├── test_spinalhdl_profile.py             # Profile auto-detect, comments, override & optional live Scala checks
│   ├── staging-contract.sh                   # build.sh CLI guards, Scala version check, .vepk input & dedup E2E
│   ├── offline-spinalhdl.sh                  # Real offline profile-config, peer auto-detect & Counter.v generation test
│   └── vepk-lifecycle-test.sh                # .vepk pack/validate/dependency graph/headless VEdit & offline RTL test
├── .github/workflows/ci.yml                  # Native GitHub Actions CI workflow
├── AGENT.md                                  # Engineering conventions & AI-agent operating instructions
└── LICENSE                                   # Repository license
```

### Staged / Installed `.vepk` Package Layout

When staged by `build.sh stage` or `build.sh pack` (via `VEdit-Scala`'s `usr/lib/scala/build-sbt-extension.sh`), the packaged `spinalhdl/` directory has the exact structure consumed by VEdit and `VEdit-Scala` (~104 MB compressed `.vepk`):

```text
spinalhdl/
├── plugin.json                               # Manifest Schema 2
├── profile.json                              # Contributed scala.profile descriptor
├── LICENSE                                   # Copied from repository root LICENSE
├── NOTICE.txt                                # Third-party notice & SpinalHDL source URL
├── licenses/
│   ├── GPL-3.0.txt
│   └── SpinalHDL-LGPL-3.0.txt
├── example/                                  # Read-only template copied to a writable dir by scala-example
├── cache-key                                 # Deterministic 16-char lowercase hex content hash
├── common-files.sha256                       # SHA-256 list of files reused from scala/usr/lib/scala/sbt-home
└── seed/                                     # Deduplicated SpinalHDL 1.15.1 / Scala 2.13.12 sbt cache delta
    ├── boot/
    ├── coursier/
    ├── global/
    └── ivy/
```

---

## Part 1: Local Verification & Offline Self-Tests

### Prerequisites

- **OS / Arch**: Linux `x86_64` (`target: "linux-x86_64"`, `runtime: "vedit-linux-x86_64-v1"`)
- **Local validation & self-tests (offline)**: Python `>= 3.10`, Bash, `tar` (`xz`), and coreutils (zero Docker, zero compilers, zero network)
- **Staging & building full offline `spinalhdl.vepk`**:
  - An unpacked **VEdit Scala `1.0.0`** plugin root (e.g., staged from `VEdit-Scala`, installed at `~/.local/share/vedit/plugins/scala`, or a `vedit-scala-1.0.0-linux-x86_64.vepk` archive)
  - Internet access for initial sbt prewarming, **or** a compatible prewarmed `--seed` directory for 100% offline builds
- **Packing `.vepk` & headless VEdit host tests**: A matching VEdit Linux `x86_64` release (`VEdit-<version>-x86_64.AppImage` or an extracted `AppDir` containing `AppRun`)

### 1. Run the Quick Manifest & Profile Check

```bash
bash build.sh check
```

Verifies `protocol/v1.json` invariants and `docs/PLUGIN_PROTOCOL.md` sync, validates `plugin/plugin.json` against Manifest Schema 2 and `plugin/profile.json` against `VEdit-Scala`'s profile schema, cross-checks `scripts/versions.env` against `plugin/example/` and `plugin/NOTICE.txt`, and exercises sbt literal auto-detection and `.vedit-scala-profile` override logic.

### 2. Run the Full Local Offline Self-Test Suite (Zero Network, Zero Docker)

```bash
bash test.sh
```

Runs all 4 offline stages (syntax checks, catalog/manifest/profile/pins validation, profile matching tests, and `build.sh` CLI guards + synthetic deduplication contract tests) in about one second.

---

## Part 2: Building & Packaging `spinalhdl.vepk`

Because SpinalHDL extends `VEdit-Scala`, `build.sh` uses `VEdit-Scala`'s versioned recipe (`usr/lib/scala/build-sbt-extension.sh`) to prewarm SpinalHDL `1.15.1`, deduplicate shared files against `scala/usr/lib/scala/sbt-home`, and compute `cache-key`. You can pass `--scala` as either an unpacked `scala/` directory **or** a `scala.vepk` archive (or set `VEDIT_SCALA_ROOT`).

### Option A: Template Workflow (`build.sh pack`)

`build.sh pack` accepts either an executable `VEdit.AppImage` or an extracted `AppDir` (with `AppRun`):

```bash
editor=/absolute/path/to/VEdit-<version>-x86_64.AppImage
scala=/absolute/path/to/stage/scala   # or /absolute/path/to/vedit-scala-1.0.0-linux-x86_64.vepk
chmod +x "$editor"                    # if using an AppImage

# Online prewarm + stage + pack + validate into dist/packages/spinalhdl.vepk:
bash build.sh pack "$editor" --scala "$scala"

# 100% offline build reusing a prewarmed SpinalHDL sbt cache:
bash build.sh pack "$editor" --scala "$scala" --seed /absolute/path/to/spinalhdl-prewarm

# Pack an already-staged spinalhdl/ directory directly:
bash build.sh pack "$editor" --staged /absolute/path/to/stage/spinalhdl
```

The validated package is written to `dist/packages/spinalhdl.vepk` (override with `--out <dir>`).

### Option B: Upstream-Compatible Staging Workflow (`build.sh stage` / `--scala`)

`build.sh` stays compatible with upstream `VEdit/plugins/spinalhdl/build.sh` flags:

```bash
# Stage unpacked spinalhdl/ directory (and optionally pack with --vepk):
bash build.sh stage --scala /path/to/stage/scala --out /path/to/stage \
  [--seed /path/to/spinalhdl-prewarm] [--vepk /path/to/vedit-vepk]

# Upstream direct-flag form (identical to `stage`):
bash build.sh --scala /path/to/stage/scala --out /path/to/stage \
  --seed /path/to/spinalhdl-prewarm

# Pack and validate manually using AppRun:
/path/to/AppDir/AppRun --vepk pack /path/to/stage/spinalhdl /path/to/spinalhdl.vepk
/path/to/AppDir/AppRun --vepk validate /path/to/spinalhdl.vepk
```

`build.sh stage` validates that `--scala` matches the exact declared dependency (`scala` `1.0.0`), rejects seeds containing `chisel*.jar`, `*firtool*`, or any `scala-compiler-2.13.*.jar` other than `2.13.12`, writes `common-files.sha256` and `cache-key`, and prints `STAGED id=spinalhdl root=<dir>/spinalhdl bytes=<size> common-files=<count>`.

### Full `.vepk` Lifecycle, Headless VEdit & Real Offline RTL Verification

```bash
# Stage 5 lightweight: deterministic pack, dependency checks, headless offscreen VEdit startup:
bash test.sh --editor /absolute/path/to/VEdit-<version>-x86_64.AppImage

# Stage 5 full: real Scala 1.0.0 + build spinalhdl.vepk from seed + headless VEdit + real offline Counter.v RTL:
bash test.sh \
  --editor /absolute/path/to/VEdit-<version>-x86_64.AppImage \
  --scala /absolute/path/to/vedit-scala-1.0.0-linux-x86_64.vepk \
  --seed /absolute/path/to/spinalhdl-prewarm

# Or validate an already-built spinalhdl.vepk against a real Scala package:
bash test.sh \
  --editor /absolute/path/to/VEdit-<version>-x86_64.AppImage \
  --scala /absolute/path/to/vedit-scala-1.0.0-linux-x86_64.vepk \
  --package /absolute/path/to/spinalhdl.vepk
```

All install/replace/remove tests run in an isolated temporary `--root` directory and never touch `~/.local/share/vedit/plugins`.

---

## Part 3: Installing & Using in VEdit

### 1. Install, Replace, or Remove `.vepk`

Always close running VEdit windows before modifying installed plugins. Install `scala` `1.0.0` **before** installing `spinalhdl` `1.0.0`:

```bash
editor=/absolute/path/to/VEdit-<version>-x86_64.AppImage

# Inspect manifest & validate archive:
"$editor" --appimage-extract-and-run --vepk inspect dist/packages/spinalhdl.vepk
"$editor" --appimage-extract-and-run --vepk validate dist/packages/spinalhdl.vepk

# Install dependency first, then SpinalHDL:
"$editor" --appimage-extract-and-run --vepk install /path/to/scala.vepk
"$editor" --appimage-extract-and-run --vepk install dist/packages/spinalhdl.vepk

# Upgrade / replace SpinalHDL atomically:
"$editor" --appimage-extract-and-run --vepk replace dist/packages/spinalhdl.vepk

# Uninstall (remove spinalhdl before removing scala):
"$editor" --appimage-extract-and-run --vepk remove spinalhdl
"$editor" --appimage-extract-and-run --vepk remove scala
```

If using an extracted `AppDir` (or `.tar.gz` / `.run` install), replace `"$editor" --appimage-extract-and-run` with `/absolute/path/to/AppDir/AppRun`.

### 2. Fast Development Loop Without Packing (`VEDIT_PLUGIN_PATH`)

Place both unpacked `scala/` and `spinalhdl/` directories as immediate subdirectories under one dev root:

```bash
bash build.sh stage --scala /path/to/stage/scala --seed /path/to/spinalhdl-prewarm --out "$PWD/dist/dev"
ln -sfn /path/to/stage/scala "$PWD/dist/dev/scala"

VEDIT_PLUGIN_PATH="$PWD/dist/dev" /absolute/path/to/AppDir/AppRun
```

### 3. Running SpinalHDL Projects Inside VEdit

1. Restart VEdit after installing both `scala` and `spinalhdl`.
2. Copy the bundled example to a writable workspace (or open your own SpinalHDL `build.sbt` project):
   ```bash
   cp -a "${XDG_DATA_HOME:-$HOME/.local/share}/vedit/plugins/spinalhdl/example" ~/spinalhdl-counter
   chmod -R u+w ~/spinalhdl-counter
   ```
3. Open `~/spinalhdl-counter` as the project folder in VEdit.
4. Choose **Project → Run Scala Project** (`plugin.scala.run`).
5. VEdit's output panel logs `Using offline profile spinalhdl.` and `Running sbt offline.`, compiles `CounterMain.scala`, generates `rtl/Counter.v`, and prints `SPINALHDL-OK width=8 rtl=rtl/Counter.v`.
6. Use **Project → Stop Scala Run** (`plugin.scala.stop`) at any time to cancel an active build.
7. If your project splits dependencies across `project/*.scala` (so `"com.github.spinalhdl"` does not appear in root `build.sbt`), create `.vedit-scala-profile` at the project root containing a single line:
   ```text
   spinalhdl
   ```

### 4. Running Offline From the Shell

Given installed plugin directories under `${XDG_DATA_HOME:-$HOME/.local/share}/vedit/plugins`:

```bash
plugins_root="${XDG_DATA_HOME:-$HOME/.local/share}/vedit/plugins"

# Run the bundled Counter example in a fresh writable copy:
VEDIT_SCALA_SBT_PROFILE=spinalhdl \
VEDIT_SCALA_PROFILE_ROOT="$plugins_root/spinalhdl" \
  "$plugins_root/scala/bin/scala-example" spinalhdl

# Or run sbt inside your own SpinalHDL project directory:
(
  cd /path/to/your-spinalhdl-project
  VEDIT_SCALA_SBT_PROFILE=spinalhdl \
  VEDIT_SCALA_PROFILE_ROOT="$plugins_root/spinalhdl" \
    "$plugins_root/scala/bin/sbt" run
)
```

`scala-example` prints `SCALA-EXAMPLE name=spinalhdl work=<writable-dir>` to `stderr` so you can inspect the generated `<writable-dir>/rtl/Counter.v`.

---

## Part 4: How SpinalHDL Integrates as a `VEdit-Scala` Sub-Plugin

### Manifest & Profile Contract

1. **`plugin/plugin.json`** (Manifest Schema 2, contribution-only):
   - Declares `"dependencies": [{"id": "scala", "version": "1.0.0"}]`.
   - Declares `"contributions": {"scala": {"profile": "profile.json"}}`.
   - Omits `"entrypoint"` so VEdit loads it as `kind=resources` after `scala` (`kind=protocol`).
2. **`plugin/profile.json`** (`scala.profile` descriptor Schema 1):
   ```json
   {
     "schema": 1,
     "id": "spinalhdl",
     "name": "SpinalHDL",
     "detect": ["com.github.spinalhdl"],
     "seed": "seed",
     "cacheKey": "cache-key",
     "example": "example",
     "commonFiles": "common-files.sha256"
   }
   ```

### Runtime Discovery & Execution Flow

```text
VEdit Startup
  1. Loads scala (kind=protocol, bin/vedit-scala)
  2. Verifies dependency scala == 1.0.0, loads spinalhdl (kind=resources)

User clicks Project -> Run Scala Project (in a SpinalHDL build.sbt workspace)
  VEdit ──▶ vedit-scala: command.invoked {id: "run"}
  vedit-scala ──▶ VEdit: editor.context {}                ──▶ {projectRoot, activePath}
  vedit-scala ──▶ VEdit: resource.list {key:"scala.profile"}
              ◀── [{pluginId:"spinalhdl", pluginRoot:".../spinalhdl", path:".../spinalhdl/profile.json"}]
  vedit-scala: validates profile containment, scans build.sbt for "com.github.spinalhdl"
               (or reads .vedit-scala-profile) ──▶ selects profile "spinalhdl"
  vedit-scala ──▶ VEdit: tool.run {
      program: ".../scala/bin/sbt",
      args: ["-Dsbt.offline=true", "run"],
      env: {
        COURSIER_MODE: "offline",
        VEDIT_SCALA_SBT_PROFILE: "spinalhdl",
        VEDIT_SCALA_PROFILE_ROOT: ".../spinalhdl",
        VEDIT_SCALA_PROFILE_DESCRIPTOR: ".../spinalhdl/profile.json"
      }
    }
  scala/bin/sbt:
    - Validates profile via usr/lib/scala/profile-config (rejects symlink escapes)
    - Atomically seeds writable cache under $XDG_CACHE_HOME/vedit/scala/<scala-key>/sbt/profiles/spinalhdl/<spinal-key>/
      from SHA-256-verified common-files.sha256 (in scala/usr/lib/scala/sbt-home) + spinalhdl/seed/
    - Runs offline sbt -> generates rtl/Counter.v
```

---

## Part 5: Self-Project Test Suite

`test.sh` runs 4 offline stages by default and adds Stage 5 when `--editor` is supplied:

| Stage | What It Verifies | Files |
| --- | --- | --- |
| 1. Syntax & Bytecode Checks | `py_compile` (into a temporary prefix without creating `__pycache__`) and `bash -n` across all scripts and tests | `test.sh` |
| 2. Catalog, Docs, Manifest, Profile & Pins | Verifies `protocol/v1.json` invariants, `docs/PLUGIN_PROTOCOL.md` sync, Schema 2 rules for `plugin/plugin.json`, `plugin/profile.json` schema, required license/example assets, and `scripts/versions.env` cross-file consistency | `tests/test_catalog_and_manifest.py` |
| 3. Profile Rules & Optional Live Scala Checks | Tests `build.sbt` literal scanning (including comment and `"""..."""` exclusion), coexistence with Chisel, ambiguity error, `.vedit-scala-profile` override/validation, and (when `--scala` is an unpacked root) real `profile-config` containment & `vedit-scala` wire auto-detection | `tests/test_spinalhdl_profile.py` |
| 4. `build.sh` & Staging Contract | Tests CLI error exits, mismatched Scala version rejection, missing helper rejection, `build.sh stage`, upstream direct flags, `.vepk` Scala extraction, `LICENSE` injection, `common-files.sha256` deduplication, deterministic `cache-key`, overwrite protection, and `chisel*.jar`/`*firtool*`/wrong-compiler rejection | `tests/staging-contract.sh` |
| 5. `.vepk` Lifecycle, Headless VEdit & Offline RTL *(optional `--editor`)* | Deterministic reproducible packing, `validate`/`inspect`, retired `library`/`abi` & empty manifest rejection, install-before-`scala` rejection, install + duplicate reject + atomic replace, incompatible `scala 2.0.0` replace rejection, read-only `pluginRoot` headless `QT_QPA_PLATFORM=offscreen` VEdit startup (`scala` loaded before `spinalhdl`, zero `PLUGIN rejected/stopped`), dependency-ordered removal, plus real offline `Counter.v` generation when `--scala` + `--seed`/`--package` are provided | `tests/vepk-lifecycle-test.sh`, `tests/offline-spinalhdl.sh` |

---

## Part 6: Syncing Upstream Contracts & Troubleshooting

### Syncing Upstream Protocol & Reference Files

When upgrading to a newer VEdit SDK release, verify `SHA256SUMS` and copy the upstream contracts verbatim:

```bash
sha256sum --check --ignore-missing SHA256SUMS
tmp=$(mktemp -d)
tar -xzf "/path/to/vedit-plugin-sdk-<version>-linux-x86_64.tar.gz" -C "$tmp"
cp "$tmp/vedit-plugin-sdk/protocol/v1.json" protocol/v1.json
cp "$tmp/vedit-plugin-sdk/check.py" check.py
cp "$tmp/vedit-plugin-sdk/docs/"*.md docs/
rm -rf "$tmp"
bash test.sh
```

### Troubleshooting

- **`--vepk install` refuses to install `spinalhdl`**: Install the exact dependency `scala` `1.0.0` first (`--vepk install scala.vepk`), then install `spinalhdl.vepk`.
- **`--vepk remove scala` or `replace scala-2.0.0.vepk` is rejected**: `spinalhdl` `1.0.0` pins `scala` `1.0.0`. Remove or upgrade `spinalhdl` first.
- **VEdit runs plain `sbt` instead of the SpinalHDL profile**: Verify that root `build.sbt` contains the un-commented quoted literal `"com.github.spinalhdl"`, or add `.vedit-scala-profile` containing `spinalhdl` at the project root. Check VEdit startup logs with `VEDIT_STARTUP_TRACE=1` for `PLUGIN loaded id=spinalhdl kind=resources`.
- **Opening the installed `example/` directory directly fails to write `target/` or `rtl/`**: Installed plugin directories are immutable; always copy `example/` to a writable directory (or invoke `scala/bin/scala-example spinalhdl`).
- **`incompatible shared sbt seed from Scala package`**: The installed `spinalhdl.vepk` was built against a different `VEdit-Scala` payload/mirror snapshot. Rebuild `spinalhdl.vepk` with `--scala` pointing to the matching `VEdit-Scala` `1.0.0` package.

---

## Reference Documentation & Licenses

- [protocol/v1.json](protocol/v1.json) — Machine-readable VEdit Plugin Protocol v1 catalog & JSON Schema
- [docs/PLUGIN_PROTOCOL.md](docs/PLUGIN_PROTOCOL.md) — Complete VEdit Plugin Protocol v1 specification
- [docs/PLUGIN_PACKAGE.md](docs/PLUGIN_PACKAGE.md) — `.vepk` archive format, Manifest Schema 2 & package manager rules
- [docs/PLUGIN_DEVELOPMENT.md](docs/PLUGIN_DEVELOPMENT.md) — Multi-language development & provider extraction guide
- [AGENT.md](AGENT.md) — Engineering discipline & AI-agent operating instructions
- [LICENSE](LICENSE) — Repository license
- [plugin/NOTICE.txt](plugin/NOTICE.txt), [plugin/licenses/SpinalHDL-LGPL-3.0.txt](plugin/licenses/SpinalHDL-LGPL-3.0.txt) & [plugin/licenses/GPL-3.0.txt](plugin/licenses/GPL-3.0.txt) — SpinalHDL 1.15.1 notices and LGPL-3.0 / GPL-3.0 license texts
