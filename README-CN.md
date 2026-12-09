# VEdit SpinalHDL 插件（VEdit-SpinalHDL）

[English](README.md) | 简体中文

**VEdit 的独立 Linux x86_64 SpinalHDL 离线扩展子插件**（`id: "spinalhdl"`，`version: "1.0.0"`），作为 **[VEdit-Scala](../VEdit-Scala)**（`id: "scala"`，`version: "1.0.0"`）的子插件，通过 **Manifest Schema 2**（`contributions.scala.profile`）与 **VEdit Plugin Protocol v1**（`resource.list`）接入 VEdit 的离线 Scala / `sbt` 工具链。

本插件采用**纯资源贡献型（`kind=resources`）**架构：不携带独立可执行入口，也不重复打包 JDK 或 `sbt` 启动器，而是复用 `VEdit-Scala` 的公共工具链，仅封装经过去重的 **SpinalHDL 1.15.1 + Scala 2.13.12** 离线依赖增量（`seed/` 与带 SHA-256 校验的 `common-files.sha256`）、可离线生成 Verilog 的 8 位 `Counter` 示例工程，以及无需 Docker 的本地自测套件。

---

## 核心功能与固定离线栈

### 在 VEdit 中提供的能力

- **作为 `VEdit-Scala` 子插件无缝接入**：与 `scala` `1.0.0` 一同安装后，VEdit 按依赖顺序先加载 `scala`（`kind=protocol`），再激活 `spinalhdl`（`kind=resources`）。执行 **Project → Run Scala Project**（`plugin.scala.run`）时，`vedit-scala` 自动通过 `resource.list({"key": "scala.profile"})` 发现本插件。
- **SpinalHDL 工程自动识别**：自动扫描工程根目录 `build.sbt` 中的双引号字面量（跳过 `//` 单行注释、嵌套 `/* ... */` 块注释与 `"""..."""` 多行字符串）。当且仅当命中 `"com.github.spinalhdl"` 且不与其他 Profile 冲突时，自动启用 `spinalhdl` 离线环境。
- **支持 `.vedit-scala-profile` 显式指定**：对于多文件 sbt 工程，或同时包含多个 HDL 框架依赖的工程，在工程根目录创建内容为单行 `spinalhdl` 的 `.vedit-scala-profile` 文件即可显式指定。
- **去重与严格隔离的离线缓存**：
  - 与 `VEdit-Scala` 基础 `usr/lib/scala/sbt-home` 完全相同的文件不会重复打入 `spinalhdl.vepk`，而是记录在 `common-files.sha256` 中并在初始化用户缓存前逐一做 SHA-256 校验。
  - 运行时可写缓存原子初始化到独立目录：
    `${XDG_CACHE_HOME:-$HOME/.cache}/vedit/scala/<scala-cache-key>/sbt/profiles/spinalhdl/<spinalhdl-cache-key>/`。
  - 强制工具栈隔离：构建与测试阶段严格要求仅存在 `scala-compiler-2.13.12.jar`，并拦截任何 Chisel 相关污染产物（`chisel*.jar`、`*firtool*`）。
- **只读 `pluginRoot` 与 CentOS 7 兼容**：安装后的插件目录完全只读即可正常使用；通过 `VEdit-Scala` 继承 Eclipse Temurin JDK 21 与 `$VEDIT_PLUGIN_EXEC` 运行时（兼容 glibc 2.17+）。
- **随包离线 RTL 示例**：内置 `plugin/example/`（sbt `1.13.1` / Scala `2.13.12` / SpinalHDL `1.15.1` 的 8 位计数器），可完全离线生成 `rtl/Counter.v` 并打印 `SPINALHDL-OK width=8`。

### 固定版本离线栈（`scripts/versions.env`）

| 组件 | 固定版本 / Maven 坐标 | 说明 |
| --- | --- | --- |
| 父插件依赖 | `scala` `1.0.0`（`VEdit-Scala`） | Schema 2 精确版本依赖；提供 JDK 21、`sbt 1.13.1`、`vedit-scala` 与 `build-sbt-extension.sh` |
| SpinalHDL Core | `com.github.spinalhdl:spinalhdl-core_2.13:1.15.1` | 必需产物 `spinalhdl-core_2.13-1.15.1.jar`；LGPL-3.0 |
| SpinalHDL Lib | `com.github.spinalhdl:spinalhdl-lib_2.13:1.15.1` | SpinalHDL 标准硬件库；LGPL-3.0 |
| 工程 Scala 编译器 | `2.13.12` | 与 Scala 基础 / Chisel（`2.13.18`）完全隔离 |
| `sbt` 启动器 | `1.13.1` | 复用 `VEdit-Scala`；`plugin/example/project/build.properties` 固定 `sbt.version=1.13.1` |
| 上游 SpinalHDL 提交 | `29acb00d94a438b959655fc7db981ac734c2d27c` | 源码溯源记录在 `plugin/NOTICE.txt` |

### 能力范围与已知边界

- **强依赖 `VEdit-Scala` `1.0.0`**：未安装 `scala` `1.0.0` 前 VEdit 会拒绝安装 `spinalhdl`；`spinalhdl` 已安装时 VEdit 会阻止卸载 `scala` 或将其替换为不兼容版本（如 `2.0.0`）。
- **语法高亮与生成 RTL 的分析**：`.scala`/`.sbt` 语法高亮以及生成后的 Verilog/SystemVerilog 诊断与 LSP（`verible`、`slang`、`slang-server`）内置于 VEdit 主程序。
- **额外第三方 Maven 依赖**：内置离线缓存覆盖 `spinalhdl-core` `1.15.1`、`spinalhdl-lib` `1.15.1`、Scala `2.13.12` 与 `sbt 1.13.1`。若工程引入其他第三方 Maven 库，需预先缓存或在联网环境解析。
- **无需独立原生工具二进制**：与 Chisel 需要随包附带 `firtool` 不同，SpinalHDL 直接在 JVM 上生成 Verilog，因此 `profile.json` 不声明 `tool` 字段。

---

## 目录结构

```text
VEdit-SpinalHDL/
├── plugin/                                   # 打包进入 spinalhdl.vepk 的插件源文件
│   ├── plugin.json                           # Schema 2 清单（id: "spinalhdl"，依赖 scala 1.0.0，贡献 scala.profile）
│   ├── profile.json                          # Scala sbt Profile v1 描述文件（detect: ["com.github.spinalhdl"]）
│   ├── NOTICE.txt                            # SpinalHDL 1.15.1 LGPL-3.0 与上游源码声明
│   ├── licenses/
│   │   ├── GPL-3.0.txt                       # GNU GPL v3（LGPL-3.0 所引用）
│   │   └── SpinalHDL-LGPL-3.0.txt            # GNU LGPL v3（SpinalHDL 许可证）
│   └── example/                              # 离线 SpinalHDL 1.15.1 / Scala 2.13.12 计数器示例工程
│       ├── build.sbt
│       ├── project/build.properties
│       └── src/main/scala/CounterMain.scala
├── scripts/
│   └── versions.env                          # 固定的 SpinalHDL、Scala、sbt、依赖版本与上游提交锚点
├── protocol/
│   └── v1.json                               # 上游 VEdit Plugin Protocol v1 官方机器可读协议目录
├── docs/                                     # 上游 VEdit 协议、开发与打包规范文档
│   ├── PLUGIN_PROTOCOL.md
│   ├── PLUGIN_DEVELOPMENT.md
│   └── PLUGIN_PACKAGE.md
├── check.py                                  # 上游 VEdit 官方一致性校验器（用于 catalog/--docs）
├── build.sh                                  # 统一构建脚本：check / stage / pack（兼容上游 --scala/--out 参数）
├── test.sh                                   # 一键运行全套自工程测试的统一入口
├── tests/
│   ├── test_catalog_and_manifest.py          # 协议目录不变量、文档同步、Schema 2 清单、profile.json 与版本锚点检查
│   ├── test_spinalhdl_profile.py             # Profile 自动识别、注释排除、显式覆盖及可选实机 Scala 联调测试
│   ├── staging-contract.sh                   # build.sh 参数防护、Scala 版本检查、.vepk 输入与去重契约 E2E 测试
│   ├── offline-spinalhdl.sh                  # 实机离线 profile-config、peer 自动识别与 Counter.v 生成验证
│   └── vepk-lifecycle-test.sh                # .vepk 打包/校验/依赖图/无头 VEdit 启动加载与离线 RTL 实测
├── .github/workflows/ci.yml                  # 原生 GitHub Actions CI 工作流
├── AGENT.md                                  # 工程规范与 AI Agent 操作说明
└── LICENSE                                   # 仓库许可证
```

### 打包 / 安装后的 `.vepk` 内部布局

通过 `build.sh stage` 或 `build.sh pack`（底层调用 `VEdit-Scala` 的 `usr/lib/scala/build-sbt-extension.sh`）生成的 `spinalhdl/` 目录布局如下（`.vepk` 压缩包约 104 MB）：

```text
spinalhdl/
├── plugin.json                               # Manifest Schema 2
├── profile.json                              # 贡献给 Scala 插件的 scala.profile 描述文件
├── LICENSE                                   # 自动从仓库根目录 LICENSE 拷贝
├── NOTICE.txt                                # 第三方合规声明与 SpinalHDL 源码地址
├── licenses/
│   ├── GPL-3.0.txt
│   └── SpinalHDL-LGPL-3.0.txt
├── example/                                  # 只读示例工程（由 scala-example 复制到可写目录运行）
├── cache-key                                 # 确定性 16 位小写十六进制内容哈希
├── common-files.sha256                       # 复用 scala/usr/lib/scala/sbt-home 的共享文件 SHA-256 清单
└── seed/                                     # 去重后的 SpinalHDL 1.15.1 / Scala 2.13.12 离线 sbt 增量缓存
    ├── boot/
    ├── coursier/
    ├── global/
    └── ivy/
```

---

## 第一部分：本地校验与离线自测

### 环境要求

- **平台架构**：Linux `x86_64`（`target: "linux-x86_64"`，`runtime: "vedit-linux-x86_64-v1"`）
- **本地校验与离线自测**：Python `>= 3.10`、Bash、`tar`（`xz`）与 coreutils（零 Docker、零编译器、零网络）
- **构建与打包完整离线 `spinalhdl.vepk`**：
  - 对应版本的 **VEdit Scala `1.0.0`** 展开目录（例如由 `VEdit-Scala` `stage` 生成的目录、已安装的 `~/.local/share/vedit/plugins/scala`，或直接传入 `vedit-scala-1.0.0-linux-x86_64.vepk`）
  - 首次在线预热需要网络连接；若提供兼容的预热缓存 `--seed`，则全程 100% 离线完成
- **`.vepk` 打包与无头 VEdit 加载验证**：对应版本的 VEdit Linux `x86_64` 发布包（可执行 `VEdit-<version>-x86_64.AppImage` 或含 `AppRun` 的解压 `AppDir`）

### 1. 运行快速清单与 Profile 校验

```bash
bash build.sh check
```

检查 `protocol/v1.json` 不变量与 `docs/PLUGIN_PROTOCOL.md` 操作表同步、校验 `plugin/plugin.json`（Manifest Schema 2）与 `plugin/profile.json`（Profile v1）、核对 `scripts/versions.env` 与 `plugin/example/` 和 `plugin/NOTICE.txt` 的版本一致性，并测试 `build.sbt` 自动匹配与 `.vedit-scala-profile` 覆盖规则。

### 2. 一键运行本地全套离线自测（零网络、零 Docker）

```bash
bash test.sh
```

约 1 秒内完成 4 个离线阶段校验（语法检查、协议目录/清单/Profile/版本锚点检查、Profile 匹配规则测试、`build.sh` 参数防护与模拟去重契约测试）。

---

## 第二部分：构建与打包 `spinalhdl.vepk`

由于 SpinalHDL 是 `VEdit-Scala` 的子插件，`build.sh` 会复用 `VEdit-Scala` 自带的版本化构建配方（`usr/lib/scala/build-sbt-extension.sh`）完成 SpinalHDL `1.15.1` 缓存预热、对 `scala/usr/lib/scala/sbt-home` 的文件去重以及 `cache-key` 生成。`--scala` 参数同时支持展开的 `scala/` 目录或 `.vepk` 压缩包（也可通过环境变量 `VEDIT_SCALA_ROOT` 指定）。

### 方式 A：模板标准打包方式（`build.sh pack`）

`build.sh pack` 同时支持可执行 `VEdit.AppImage` 和解压后的 `AppDir`：

```bash
editor=/absolute/path/to/VEdit-<version>-x86_64.AppImage
scala=/absolute/path/to/stage/scala   # 或 /absolute/path/to/vedit-scala-1.0.0-linux-x86_64.vepk
chmod +x "$editor"                    # 若使用 AppImage，确保有执行权限

# 在线预热 + stage + 打包并校验，输出到 dist/packages/spinalhdl.vepk：
bash build.sh pack "$editor" --scala "$scala"

# 复用已预热的 SpinalHDL sbt 缓存，100% 离线打包：
bash build.sh pack "$editor" --scala "$scala" --seed /absolute/path/to/spinalhdl-prewarm

# 直接打包已 stage 好的 spinalhdl/ 目录：
bash build.sh pack "$editor" --staged /absolute/path/to/stage/spinalhdl
```

校验通过的包默认输出至 `dist/packages/spinalhdl.vepk`（可用 `--out <目录>` 指定输出目录）。

### 方式 B：兼容上游发布的分步构建方式（`build.sh stage` / `--scala`）

`build.sh` 完全兼容上游 `VEdit/plugins/spinalhdl/build.sh` 的参数形式：

```bash
# 仅 stage 展开的 spinalhdl/ 目录（传入 --vepk 可顺带打包）：
bash build.sh stage --scala /path/to/stage/scala --out /path/to/stage \
  [--seed /path/to/spinalhdl-prewarm] [--vepk /path/to/vedit-vepk]

# 上游直接传参形式（等价于 `stage`）：
bash build.sh --scala /path/to/stage/scala --out /path/to/stage \
  --seed /path/to/spinalhdl-prewarm

# 使用 AppRun 手动打包并校验：
/path/to/AppDir/AppRun --vepk pack /path/to/stage/spinalhdl /path/to/spinalhdl.vepk
/path/to/AppDir/AppRun --vepk validate /path/to/spinalhdl.vepk
```

`build.sh stage` 会先校验 `--scala` 的清单精确匹配 `scala 1.0.0`，拦截任何含 `chisel*.jar`、`*firtool*` 或非 `2.13.12` 版本 `scala-compiler` 的种子，生成 `common-files.sha256` 与 `cache-key`，最终输出 `STAGED id=spinalhdl root=<dir>/spinalhdl bytes=<size> common-files=<count>`。

### 运行 `.vepk` 生命周期、无头 VEdit 与实机离线 RTL 全套验证

```bash
# 第 5 阶段轻量验证：确定性打包、依赖关系校验、无头 offscreen VEdit 启动加载验证：
bash test.sh --editor /absolute/path/to/VEdit-<version>-x86_64.AppImage

# 第 5 阶段全量验证：真实 Scala 1.0.0 + 从 seed 构建 spinalhdl.vepk + 无头 VEdit + 实机离线生成 Counter.v：
bash test.sh \
  --editor /absolute/path/to/VEdit-<version>-x86_64.AppImage \
  --scala /absolute/path/to/vedit-scala-1.0.0-linux-x86_64.vepk \
  --seed /absolute/path/to/spinalhdl-prewarm

# 或直接对已有 spinalhdl.vepk 与真实 Scala 包做全量验收：
bash test.sh \
  --editor /absolute/path/to/VEdit-<version>-x86_64.AppImage \
  --scala /absolute/path/to/vedit-scala-1.0.0-linux-x86_64.vepk \
  --package /absolute/path/to/spinalhdl.vepk
```

所有安装/替换/卸载测试都在临时隔离的 `--root` 目录中执行，**不会修改你的 `~/.local/share/vedit/plugins`**。

---

## 第三部分：安装并在 VEdit 中使用

### 1. 安装、替换与卸载 `.vepk`

执行安装、替换或卸载前，请先关闭正在运行的 VEdit。必须先安装 `scala` `1.0.0`，再安装 `spinalhdl` `1.0.0`：

```bash
editor=/absolute/path/to/VEdit-<version>-x86_64.AppImage

# 查看清单并校验归档完整性：
"$editor" --appimage-extract-and-run --vepk inspect dist/packages/spinalhdl.vepk
"$editor" --appimage-extract-and-run --vepk validate dist/packages/spinalhdl.vepk

# 按依赖顺序安装（先 scala，再 spinalhdl）：
"$editor" --appimage-extract-and-run --vepk install /path/to/scala.vepk
"$editor" --appimage-extract-and-run --vepk install dist/packages/spinalhdl.vepk

# 原子更新已安装的 SpinalHDL 插件：
"$editor" --appimage-extract-and-run --vepk replace dist/packages/spinalhdl.vepk

# 按依赖逆序卸载（先卸载 spinalhdl，再卸载 scala）：
"$editor" --appimage-extract-and-run --vepk remove spinalhdl
"$editor" --appimage-extract-and-run --vepk remove scala
```

如果使用解压后的 `AppDir`（或 `.tar.gz` / `.run` 安装包），将 `"$editor" --appimage-extract-and-run` 替换为 `/absolute/path/to/AppDir/AppRun` 即可。

### 2. 免打包快速开发调试（`VEDIT_PLUGIN_PATH`）

将展开的 `scala/` 与 `spinalhdl/` 同时放在同一个开发根目录作为直接子目录：

```bash
bash build.sh stage --scala /path/to/stage/scala --seed /path/to/spinalhdl-prewarm --out "$PWD/dist/dev"
ln -sfn /path/to/stage/scala "$PWD/dist/dev/scala"

VEDIT_PLUGIN_PATH="$PWD/dist/dev" /absolute/path/to/AppDir/AppRun
```

### 3. 在 VEdit 中运行 SpinalHDL 工程

1. 安装 `scala` 与 `spinalhdl` 后重启 VEdit。
2. 复制随包示例工程到可写目录（或直接打开你自己的 SpinalHDL `build.sbt` 工程）：
   ```bash
   cp -a "${XDG_DATA_HOME:-$HOME/.local/share}/vedit/plugins/spinalhdl/example" ~/spinalhdl-counter
   chmod -R u+w ~/spinalhdl-counter
   ```
3. 在 VEdit 中打开 `~/spinalhdl-counter` 作为工程目录。
4. 点击菜单 **Project → Run Scala Project**（快捷键配置 ID：`plugin.scala.run`）。
5. VEdit 输出区会显示 `Using offline profile spinalhdl.` 与 `Running sbt offline.`，随后离线编译 `CounterMain.scala`、生成 `rtl/Counter.v` 并打印 `SPINALHDL-OK width=8 rtl=rtl/Counter.v`。
6. 运行期间随时可点击 **Project → Stop Scala Run**（`plugin.scala.stop`）中止任务。
7. 若你的工程将依赖写在 `project/*.scala`（导致根目录 `build.sbt` 中没有 `"com.github.spinalhdl"` 字面量），可在工程根目录创建 `.vedit-scala-profile` 文件，写入单行：
   ```text
   spinalhdl
   ```

### 4. 在终端直接离线运行

假设插件安装在默认目录 `${XDG_DATA_HOME:-$HOME/.local/share}/vedit/plugins`：

```bash
plugins_root="${XDG_DATA_HOME:-$HOME/.local/share}/vedit/plugins"

# 在自动创建的可写临时目录中离线运行内置 Counter 示例：
VEDIT_SCALA_SBT_PROFILE=spinalhdl \
VEDIT_SCALA_PROFILE_ROOT="$plugins_root/spinalhdl" \
  "$plugins_root/scala/bin/scala-example" spinalhdl

# 或在你自己的 SpinalHDL 工程目录下直接调用离线 sbt：
(
  cd /path/to/your-spinalhdl-project
  VEDIT_SCALA_SBT_PROFILE=spinalhdl \
  VEDIT_SCALA_PROFILE_ROOT="$plugins_root/spinalhdl" \
    "$plugins_root/scala/bin/sbt" run
)
```

`scala-example` 会在 `stderr` 打印 `SCALA-EXAMPLE name=spinalhdl work=<可写目录>`，生成的 Verilog 位于 `<可写目录>/rtl/Counter.v`。

---

## 第四部分：SpinalHDL 作为 `VEdit-Scala` 子插件的集成机制

### 清单与 Profile 契约

1. **`plugin/plugin.json`**（Manifest Schema 2，纯资源贡献型）：
   - 声明 `"dependencies": [{"id": "scala", "version": "1.0.0"}]`。
   - 声明 `"contributions": {"scala": {"profile": "profile.json"}}`。
   - 不声明 `"entrypoint"`，VEdit 在 `scala`（`kind=protocol`）之后将其加载为 `kind=resources`。
2. **`plugin/profile.json`**（`scala.profile` 描述符 Schema 1）：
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

### 运行时发现与执行流程

```text
VEdit 启动阶段
  1. 启动 scala（kind=protocol，入口 bin/vedit-scala）
  2. 校验依赖 scala == 1.0.0，加载 spinalhdl（kind=resources）

用户在 SpinalHDL 工程中点击 Project -> Run Scala Project
  VEdit ──▶ vedit-scala: command.invoked {id: "run"}
  vedit-scala ──▶ VEdit: editor.context {}                ──▶ {projectRoot, activePath}
  vedit-scala ──▶ VEdit: resource.list {key:"scala.profile"}
              ◀── [{pluginId:"spinalhdl", pluginRoot:".../spinalhdl", path:".../spinalhdl/profile.json"}]
  vedit-scala: 校验 Profile 路径防逃逸，扫描 build.sbt 中的 "com.github.spinalhdl"
               （或读取 .vedit-scala-profile）──▶ 选中 spinalhdl Profile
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
    - 调用 usr/lib/scala/profile-config 严格校验包内路径 containment（拒绝符号链接逃逸）
    - 按 common-files.sha256（SHA-256 核对 scala/usr/lib/scala/sbt-home）+ spinalhdl/seed/
      原子初始化可写缓存到 $XDG_CACHE_HOME/vedit/scala/<scala-key>/sbt/profiles/spinalhdl/<spinal-key>/
    - 离线执行 sbt ──▶ 生成 rtl/Counter.v
```

---

## 第五部分：自工程测试体系说明

`test.sh` 默认执行 4 个离线测试阶段，传入 `--editor` 时追加第 5 阶段：

| 阶段 | 验证内容 | 对应文件 |
| --- | --- | --- |
| 1. 语法与字节码检查 | 使用临时前缀执行 `py_compile`（不污染 `__pycache__`）并对所有脚本执行 `bash -n` 语法检查 | `test.sh` |
| 2. 协议目录、文档、清单、Profile 与版本锚点 | 校验 `protocol/v1.json` 不变量、`docs/PLUGIN_PROTOCOL.md` 操作表同步、`plugin/plugin.json` Schema 2 规则、`plugin/profile.json` 结构、必需许可/示例文件以及 `scripts/versions.env` 跨文件一致性 | `tests/test_catalog_and_manifest.py` |
| 3. Profile 匹配规则与可选实机 Scala 联调 | 测试 `build.sbt` 字面量扫描（含注释与 `"""..."""` 排除）、与 Chisel 共存识别、多 Profile 冲突提示、`.vedit-scala-profile` 覆盖/合法性检查；传入展开 `--scala` 时同步调用真实 `profile-config` 防逃逸检查与 `vedit-scala` 线协议自动识别 | `tests/test_spinalhdl_profile.py` |
| 4. `build.sh` 与暂存去重契约 | 测试参数错误退出码、Scala 版本不匹配拦截、缺失 `build-sbt-extension.sh` 拦截、`build.sh stage`、上游兼容参数、`.vepk` 格式 Scala 解包、根 `LICENSE` 注入、`common-files.sha256` 去重与确定性 `cache-key`、防覆盖保护及 `chisel*.jar`/`*firtool*`/错误编译器拦截 | `tests/staging-contract.sh` |
| 5. `.vepk` 生命周期、无头 VEdit 与实机离线 RTL（`--editor`） | 确定性可复现打包、`validate`/`inspect`、废弃 `library`/`abi` 与空清单拒绝、未装 `scala` 拒绝安装、安装/重复拒绝/原子替换、阻止不兼容 `scala 2.0.0` 替换、只读 `pluginRoot` 无头 `QT_QPA_PLATFORM=offscreen` 启动断言（`scala` 先于 `spinalhdl` 加载，零 `PLUGIN rejected/stopped`）、按依赖顺序卸载；同时传入 `--scala` + `--seed`/`--package` 时追加实机离线 `Counter.v` 生成验证 | `tests/vepk-lifecycle-test.sh`、`tests/offline-spinalhdl.sh` |

---

## 第六部分：上游同步与常见问题排查

### 从新版 VEdit SDK 同步上游协议与参考文档

下载新版 `vedit-plugin-sdk-<version>-linux-x86_64.tar.gz` 与 `SHA256SUMS`，核对哈希后覆盖更新上游契约文件：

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

### 常见问题排查

- **`--vepk install` 拒绝安装 `spinalhdl`**：请先安装清单指定的精确依赖 `scala` `1.0.0`（`--vepk install scala.vepk`），再安装 `spinalhdl.vepk`。
- **`--vepk remove scala` 或替换为 `scala 2.0.0` 被拦截**：`spinalhdl` `1.0.0` 精确依赖 `scala` `1.0.0`，请先卸载或同步升级 `spinalhdl`。
- **VEdit 仍以普通 `sbt` 运行而未切换到 SpinalHDL Profile**：请检查工程根目录 `build.sbt` 中是否包含未被注释的双引号字面量 `"com.github.spinalhdl"`，或在工程根目录放置内容为 `spinalhdl` 的 `.vedit-scala-profile`。也可以用 `VEDIT_STARTUP_TRACE=1` 启动 VEdit 检查 `PLUGIN loaded id=spinalhdl kind=resources`。
- **直接打开安装目录中的 `example/` 报无法写入 `target/` 或 `rtl/`**：已安装的插件目录为只读目录，请先将 `example/` 复制到可写工作目录，或使用 `scala/bin/scala-example spinalhdl` 自动复制运行。
- **提示 `incompatible shared sbt seed from Scala package`**：当前 `spinalhdl.vepk` 与已安装的 `VEdit-Scala` payload/镜像快照不一致，请使用当前安装的 `VEdit-Scala` `1.0.0` 作为 `--scala` 重新构建 `spinalhdl.vepk`。

---

## 参考文档与许可说明

- [protocol/v1.json](protocol/v1.json) — VEdit Plugin Protocol v1 机器可读方法目录与 Schema
- [docs/PLUGIN_PROTOCOL.md](docs/PLUGIN_PROTOCOL.md) — VEdit Plugin Protocol v1 完整规范
- [docs/PLUGIN_PACKAGE.md](docs/PLUGIN_PACKAGE.md) — `.vepk` 归档格式、Manifest Schema 2 与包管理规则
- [docs/PLUGIN_DEVELOPMENT.md](docs/PLUGIN_DEVELOPMENT.md) — 多语言开发与语言插件独立拆分指南
- [AGENT.md](AGENT.md) — 工程规范与 AI Agent 操作说明
- [LICENSE](LICENSE) — 仓库许可证
- [plugin/NOTICE.txt](plugin/NOTICE.txt)、[plugin/licenses/SpinalHDL-LGPL-3.0.txt](plugin/licenses/SpinalHDL-LGPL-3.0.txt) 与 [plugin/licenses/GPL-3.0.txt](plugin/licenses/GPL-3.0.txt) — SpinalHDL 1.15.1 合规声明与 LGPL-3.0 / GPL-3.0 许可文本
