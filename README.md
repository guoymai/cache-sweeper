# Cache Sweeper

一个轻量、原生的 macOS 应用，用来扫描磁盘上的开发项目并清理构建缓存与可再生成目录，释放磁盘空间。

![Cache Sweeper 界面](docs/screenshot.png)

它只删除**可以重新生成的产物**（构建目录、依赖目录、缓存），不碰源码、不碰锁文件；清理时是把目录**移到废纸篓**，不是永久删除，误删可恢复。

## 特性

- **原生 Swift / AppKit**，无第三方依赖、无运行时依赖，应用包约 750 KB。
- **多项目类型**：Rust、Electron、Node.js、Python、Java/Gradle、Flutter/Dart、CMake，以及「全部类型」总览。
- 左侧类型栏用图标 + 数量展示各类型可清理目录，点击即可过滤右侧列表。
- 右侧结果表显示项目类型（图标 + 文字）、项目路径、清理目录、占用体积、文件数、最后修改时间。
- **点击表头排序**（升/降序切换），默认按占用从大到小。
- 按**实际磁盘占用**（`st_blocks`）统计，小于 1 GB 显示 MB，达到 1 GB 自动切为 GB。
- 支持多选、全选，清理前弹窗列出**每一个完整路径**并二次确认。
- 可配置默认扫描目录（支持 `~`、多个目录），窗口大小和左右分栏宽度会自动记忆。
- 提供**只读命令行模式**，方便脚本调用。
- 扫描基于 POSIX 目录遍历 + 并发体积统计，16 万文件约 12 秒。

## 支持的项目类型与清理目录

| 项目类型 | 识别文件 | 清理目录 |
|---|---|---|
| Rust | `Cargo.toml` | `target/`（含 `.cargo/config.toml` 里自定义的 `target-dir`，支持相对路径与 `~`） |
| Electron | `package.json`（依赖含 electron） | `node_modules`, `dist`, `build`, `out`, `.cache`, `.vite`, `.next`, `.nuxt`, `.parcel-cache`, `release`, `coverage` |
| Node.js | `package.json` | 同上 |
| Python | `pyproject.toml` / `setup.py` / `requirements.txt` | `build`, `dist`, `.pytest_cache`, `.mypy_cache`, `.ruff_cache`, `.tox`, `htmlcov`，以及递归查找的 `__pycache__`、`*.egg-info` |
| Java / Gradle | `build.gradle` / `build.gradle.kts` / `pom.xml` | `build`, `.gradle`, `target` |
| Flutter / Dart | `pubspec.yaml` | `build`, `.dart_tool` |
| CMake | `CMakeLists.txt` | `build`, `cmake-build-debug`, `cmake-build-release` |

扫描时会自动跳过 `.git`、依赖目录、虚拟环境（`.venv`/`venv`）、工具链缓存等，避免把依赖误判为项目；多个 workspace 共享同一个 target 目录时只统计一次。

> 不会清理 `~/.cargo/registry`、`~/.cargo/git` 等全局缓存——已下载的依赖会保留，清理后仍可离线重新构建。

## 安装

### 方式一：下载已构建版本（推荐）

从 [Releases](https://github.com/guoymai/cache-sweeper/releases) 下载最新的 `CacheSweeper-<版本>.zip`，解压后把 `Cache Sweeper.app` 拖到「应用程序」目录即可。

### 方式二：从源码构建（需要 macOS 11+ 与 Xcode 命令行工具）

```bash
git clone <your-repo-url>
cd CacheSweeper
./build.sh
open "build/Cache Sweeper.app"
```

构建产物在 `build/Cache Sweeper.app`。如需安装到应用程序目录：

```bash
cp -R "build/Cache Sweeper.app" /Applications/
```

应用为 ad-hoc 签名（`codesign --sign -`）。首次打开若被 Gatekeeper 拦截，可在「访达 → 应用程序」中右键 → 打开。

### 附：从源码重新生成图标（可选）

`AppIcon.icns` 已包含在仓库中。`make_icon.swift` 用原生 Core Graphics 绘制图标，如需修改后重新生成：

```bash
swift make_icon.swift AppIcon.iconset
iconutil -c icns AppIcon.iconset -o AppIcon.icns
```

## 使用

### 图形界面

1. 在「扫描范围」里设置要扫描的根目录，默认是你的主目录：
   - **添加目录…**：临时加入一个目录参与本次扫描；
   - **默认设置…**：设置下次启动自动使用的目录（多个用英文逗号分隔，支持 `~`），可选择目录或恢复主目录；
   - **开始扫描**（回车键）：执行/取消扫描。
2. 扫描完成后，在左侧点选类型过滤，在右侧勾选要清理的条目（默认全选）。
3. 点击**移到废纸篓…**，确认弹窗中列出的完整路径。
4. 磁盘空间在**清空废纸篓后**才会真正释放。

其他入口：

- **磁盘授权…**：打开系统「完全磁盘访问权限」设置页，给应用授权后即可避免逐个目录的授权弹窗（见下）。
- 双击结果表某一行：在访达中显示该目录。

### 命令行（只读扫描）

```bash
# 扫描一个或多个目录，输出制表符分隔的结果
"Cache Sweeper.app/Contents/MacOS/CacheSweeper" --scan ~/projects /Volumes/Data

# 帮助
"Cache Sweeper.app/Contents/MacOS/CacheSweeper" --help
```

命令行模式**不执行任何删除**，只列出可清理目录、体积、文件数和路径，便于脚本处理。

## 关于 macOS 权限

扫描受隐私保护目录（如 `~/Documents`、`~/Downloads`、桌面、外接磁盘）时，系统会逐个目录索要权限。程序无法自行授予，但开启一次**完全磁盘访问权限**即可一劳永逸：

1. 点击界面上的**磁盘授权…**按钮；
2. 在系统设置里找到 **Cache Sweeper**，打开开关；
3. 重启应用后扫描不会再弹窗。

> 权限绑定应用签名与 Bundle ID。每次更新并重新签名应用后，需要重新勾选一次。
>
> 若不想授予完全磁盘访问，可把默认目录设为一个已授权的具体项目文件夹。

## 清理 `target` 这类目录的影响

以 Rust 的 `target/` 为例，它存放编译产物与增量缓存，删除等价于 `cargo clean`：

- 不会改源码、不动 `Cargo.lock`，也不会删除已下载的依赖；
- 下次构建会从零重编译，明显变慢，直到增量缓存重新生成；
- 指向其中二进制的 IDE 运行配置/脚本需重新构建后才能用；
- 其他类型项目的清理目录同理，都是可重新生成的产物。

由于应用是**移到废纸篓**而非直接抹除，误删可以恢复，但空间要清空废纸篓后才会释放。

## 项目结构

```
CacheSweeper/
├── Sources/
│   ├── main.swift              # 入口：区分 GUI 与 CLI 模式
│   ├── AppDelegate.swift       # 界面、交互、清理确认流程
│   ├── CacheSweeperCore.swift  # 扫描/统计核心、CLI、体积格式化
│   └── ProjectTypes.swift      # 项目类型定义与识别规则
├── Info.plist                  # 应用包配置
├── build.sh                    # 编译并打包为 .app
├── make_icon.swift             # 生成图标的绘制脚本
├── AppIcon.icns / AppIcon.iconset/  # 应用图标
├── docs/screenshot.png         # 界面截图
└── .gitignore
```

## 稳定性说明

- 窗口尺寸由 macOS 原生 autosave 机制保存；左右分栏宽度在应用正常退出（关窗或 Cmd+Q）时保存。强制杀进程时，最后一次分栏调整可能来不及保存。
- Bundle ID 曾从 `com.local.rustcachesweeper` 改为 `com.local.cachesweeper`。旧设置迁移逻辑仍在代码中（有意保留），老用户保存的默认扫描目录会被自动搬迁。

## 许可

MIT License。可自由使用、修改和分发。
