# AGENT.md

Operating instructions for any AI agent working in this repository (`VEdit-SpinalHDL`).
Adapted from `VEdit`, `VEdit-Plugin-Template`, and `VEdit-Scala` engineering discipline and the **Plugin Protocol v1** / **Manifest Schema 2** contracts.

## 1. Read first

- At the start of every session, read this file, then the paths relevant to your task:
  - [README.md](README.md) / [README-CN.md](README-CN.md)
  - [protocol/v1.json](protocol/v1.json) (canonical machine-readable method catalog, limits, errors, manifest schema)
  - [docs/PLUGIN_PROTOCOL.md](docs/PLUGIN_PROTOCOL.md)
  - [docs/PLUGIN_PACKAGE.md](docs/PLUGIN_PACKAGE.md)
  - [docs/PLUGIN_DEVELOPMENT.md](docs/PLUGIN_DEVELOPMENT.md)
  - [plugin/plugin.json](plugin/plugin.json), [plugin/profile.json](plugin/profile.json), [scripts/versions.env](scripts/versions.env), [build.sh](build.sh), [test.sh](test.sh)
- Prefer this repository's own protocol catalog, docs, tests, and scripts over assumptions. When a
  document and the code disagree, report the conflict instead of silently picking one.

## 2. Plan before acting

- State the goal in one sentence, then list the steps you will take.
- Keep a todo list for any task with two or more steps, and update it as steps finish.
- Surface open questions and assumptions before making a large change.

## 3. Small diffs

- Make the smallest change that satisfies the request; no drive-by refactors and no
  reformatting of code you did not need to touch.
- Match the style, naming, and structure already in the tree.

## 4. Commands

This repository is the standalone Linux x86_64 **SpinalHDL** sub-plugin (`id: "spinalhdl"`, `version: "1.0.0"`)
of **`VEdit-Scala`** (`id: "scala"`, `version: "1.0.0"`), targeting VEdit **Plugin Protocol v1**,
**Manifest Schema 2** (contribution-only `kind=resources`), and runtime **`vedit-linux-x86_64-v1`**.
All default checks and self-tests run natively and offline with Python 3.10+, Bash, and coreutils
(zero Docker, zero network, zero Scala build dependency).

- **Quick manifest, catalog & profile check**: `bash build.sh check`
  - Runs `tests/test_catalog_and_manifest.py` and `tests/test_spinalhdl_profile.py`.
- **Full local offline self-test suite**: `bash test.sh`
  - Runs 4 lightweight offline stages:
    1. Python `py_compile` and Bash `bash -n` syntax checks across scripts and tests.
    2. Protocol catalog invariants, `docs/PLUGIN_PROTOCOL.md` sync, Schema 2 manifest, `profile.json`, example, notices, and `scripts/versions.env` pin cross-checks (`tests/test_catalog_and_manifest.py`).
    3. SpinalHDL `scala.profile` auto-detection, comment/multiline exclusion, `.vedit-scala-profile` override, and optional live `VEdit-Scala` peer/config checks (`tests/test_spinalhdl_profile.py`).
    4. `build.sh` CLI guards, Scala version mismatch checks, `.vepk` Scala extraction, exclusion filters (`chisel*.jar`, `*firtool*`), and synthetic deduplication round-trip (`tests/staging-contract.sh`).
- **Stage complete offline `spinalhdl/` directory**:
  `bash build.sh stage --scala /abs/path/to/scala-root-or-vepk --out /abs/path/to/stage [--seed /abs/path/to/spinalhdl-prewarm] [--vepk /abs/path/to/vedit-vepk]`
  - Also accepts upstream-compatible direct flags (`bash build.sh --scala ... --out ...`).
  - Delegates prewarming, deduplication (`common-files.sha256`), and `cache-key` generation to Scala's `usr/lib/scala/build-sbt-extension.sh`.
- **Pack & validate `.vepk` with a VEdit release**:
  `bash build.sh pack /abs/path/to/VEdit-or-AppDir --scala /abs/path/to/scala-root-or-vepk [--seed /abs/path/to/spinalhdl-prewarm] [--staged /abs/path/to/stage/spinalhdl] [--out /abs/path/to/dir]`
  - Writes and validates `dist/packages/spinalhdl.vepk`.
- **Full self-test including `.vepk` lifecycle, headless VEdit startup & real offline RTL**:
  - Lightweight lifecycle & headless VEdit host check:
    `bash test.sh --editor /abs/path/to/VEdit-or-AppDir`
  - Full real Scala + real SpinalHDL build + headless VEdit + real offline `Counter.v` generation:
    `bash test.sh --editor /abs/path/to/VEdit-or-AppDir --scala /abs/path/to/scala-root-or-vepk --seed /abs/path/to/spinalhdl-prewarm`

### Upstream contract files (`protocol/`, `check.py`, `docs/`)

- `protocol/v1.json`, `check.py`, and `docs/PLUGIN_*.md` come verbatim from upstream VEdit
  (`scripts/package-plugin-sdk.sh`).
- **Do not modify `protocol/v1.json` or `check.py` to work around a plugin defect.** Treat them as
  upstream contracts; sync them only from a SHA-256-verified `vedit-plugin-sdk-<version>-linux-x86_64.tar.gz`
  matching the target VEdit release.

### SpinalHDL Sub-Plugin & `scala.profile` Invariants

- **Contribution-only Schema 2 package (`kind=resources`)**:
  - `plugin/plugin.json` MUST declare exact dependency `{"id": "scala", "version": "1.0.0"}` and
    `"contributions": {"scala": {"profile": "profile.json"}}`.
  - Do NOT add `"entrypoint"`, `"library"`, or `"abi"` to `plugin/plugin.json`.
- **Profile descriptor contract (`plugin/profile.json`)**:
  - `schema: 1`, `id: "spinalhdl"` (must match manifest `id`), `detect: ["com.github.spinalhdl"]`,
    `seed: "seed"`, `cacheKey: "cache-key"`, `example: "example"`, `commonFiles: "common-files.sha256"`.
  - No `tool` block (SpinalHDL needs no extra native executable).
  - Every path MUST stay strictly inside the installed `spinalhdl` plugin root; never create symlinks
    escaping the package root.
- **Compiler isolation & zero contamination**:
  - SpinalHDL `1.15.1` targets Scala `2.13.12` (`sbt 1.13.1`).
  - Keep `VEDIT_SBT_EXCLUDED_FILES` filtering `chisel*.jar` and `*firtool*`, and require only
    `scala-compiler-2.13.12.jar` plus `spinalhdl-core_2.13-1.15.1.jar` in the staged seed.
- **Immutable `pluginRoot` & deduplication**:
  - Installed `spinalhdl/` directories MUST work when strictly read-only (`chmod -R u-w`).
  - Shared files identical to Scala's `usr/lib/scala/sbt-home` belong in `common-files.sha256`,
    not duplicated in `seed/`. Writable runtime caches live under
    `${XDG_CACHE_HOME:-$HOME/.cache}/vedit/scala/<scala-cache-key>/sbt/profiles/spinalhdl/<spinalhdl-cache-key>/`.
- **Single-source repository `LICENSE`**:
  - Keep `LICENSE` at the repository root and let `build.sh` include it when staging; do not
    duplicate root `LICENSE` inside `plugin/`. Keep upstream SpinalHDL third-party license texts
    in `plugin/licenses/SpinalHDL-LGPL-3.0.txt` and `plugin/licenses/GPL-3.0.txt`.

## 5. Verification

- Re-run `bash test.sh` (and `bash test.sh --editor <VEdit-or-AppDir>` — plus `--scala` and `--seed`
  when available — whenever manifests, `profile.json`, `build.sh`, example sources, or packaging
  rules change) and quote observed output.
- Never weaken or edit a test or gate to make a broken change pass; fix the cause or report the defect.

## 6. Git discipline

- Work lands through pull requests on feature/fix/chore/docs branches rather than rewriting
  published history (no amend/rebase/force-push on shared branches).
- Stage only your task's explicit paths; never `git add -A` and never `git commit -a`.
  If `index.lock` contends, retry instead of deleting the lock.
- Use conventional commit messages such as `<type>(<scope>): <summary>`.
- Keep generated `dist/` and `__pycache__/` artifacts untracked.

## 7. Delegation and evidence

- Split large tasks into bounded steps with separate implementation and verification.
- Record concrete commands and observed output when reporting completion; a claim without
  observed verification is incomplete.

## 8. Security

- Never commit or echo secrets, tokens, or credentials. Keep test logs secret-free.
- Verify Scala dependency manifest versions before staging, validate profile containment strictly
  within the package root, and distribute `.vepk` packages with `SHA256SUMS`.
