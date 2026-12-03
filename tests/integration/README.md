# TextE 集成测试（tests/integration）

本目录是 **WP-4** 交付的全链路测试基座，对应 `docs/SPEC.md` §8 的测试矩阵 T1–T13
与 `docs/PLAN.md` §6 的 M4 退出标准。

## 文件

| 文件 | 作用 |
|---|---|
| `run-linux.sh` | Linux/Wayland 主流程：构建 → 单元测试 → Wayland 冒烟 → 编码/二进制样例 → 大文件 → 性能参考值 |
| `gen-large.sh` | 按需生成 8/16/64/65 MiB、超长行、超多行样例到 `/tmp/opencode/texte-large/`（不入库） |
| `run-wine.sh` | **说明性脚本**：Windows 路线文档；本期无 PE 产物，默认打印说明并跳过 |
| `README.md` | 本文件：执行说明 + 测试矩阵逐项对照 + 已知不适用项 |

`run-linux.sh` 的日志写到 `tests/integration/out/`（已在 `.gitignore` 中排除）。

## 快速开始

```sh
# 1. 构建并跑全部可自动化项
./tests/integration/run-linux.sh

# 2. 复用已有 build/，只跑测试与冒烟
./tests/integration/run-linux.sh --skip-build

# 3. 跳过耗时的大文件环节
./tests/integration/run-linux.sh --no-large

# 4. 自定义构建目录 / 大文件目录
BUILD_DIR=build-debug LARGE_DIR=/data/tmp/texte-large ./tests/integration/run-linux.sh
```

退出码：`0` = 无 FAIL（SKIP 不算失败）；`1` = 存在 FAIL（末尾列出失败项）。

### 单独生成大文件

```sh
./tests/integration/gen-large.sh              # 全部（约 160 MiB）
./tests/integration/gen-large.sh --only 8     # 只生成 8MiB.txt
./tests/integration/gen-large.sh --only long  # 只生成超长行
./tests/integration/gen-large.sh --only many  # 只生成超多行
OUT_DIR=/data/tmp/texte-large ./tests/integration/gen-large.sh
```

| 样例 | 大小 / 形态 | 期望行为 |
|---|---|---|
| `8MiB.txt` | 8,388,608 字节 | 确认后加载（`SOFT_MAX_BYTES` 边界，等于阈值不确认） |
| `16MiB.txt` | 16 MiB | 确认后加载 |
| `64MiB.txt` | 67,108,864 字节 | 确认后加载（`HARD_MAX_BYTES` 边界，等于阈值仍加载） |
| `65MiB.txt` | 68,157,440 字节 | **立即拒绝**（> `HARD_MAX_BYTES`） |
| `longline.txt` | 单行 200,000 字符 | 确认后加载，高亮自动关闭并提示 |
| `manylines.txt` | 760,000 行（约 6 MiB） | 确认后加载，高亮自动关闭并提示 |

> `manylines.txt` 刻意保持体积 < 8 MiB，以便单独触发“行数 > 750000”判据，
> 不与“体积 > 8 MiB”混淆。所有样例内容可预测（ASCII），便于人工核对是否截断。

## 手动验证（脚本无法自动化的部分）

脚本只能验证“进程不崩溃、不卡死”。以下必须人工确认，建议逐条打勾。

```sh
# 启动（开发期 schema 未安装，必须显式指定）
GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte

# 打开指定文件
GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte tests/data/encoding/gbk.txt
```

### 编码样例（T3）

```sh
for f in tests/data/encoding/*; do
  echo "== $f"
  GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte "$f"
done
```

逐项确认：状态栏编码名正确（如 `GBK`、`BIG5`、`SHIFT_JIS`、`EUC-KR`、`WINDOWS-1252`、
`UTF-16LE`），内容无乱码；UTF-16/32 带 BOM 的样例不显示 BOM 字符。

### 二进制拦截（T4）

```sh
GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte /usr/bin/gcc
GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte tests/data/binary/png-head.bin
```

确认弹出“该文件疑似二进制文件，TextE 不支持编辑”，编辑器内容不变；
用 UTF-16LE BOM 的文本样例确认**不**被误杀。

## 测试矩阵对照（SPEC §8）

| # | 类别 | 自动化 | 人工 | 说明 |
|---|---|---|---|---|
| T1 | 构建 | ✅ | — | `meson setup` + `ninja` + `meson test` 全绿 |
| T2 | Wayland 运行 | ⚠️ 部分 | ✅ | 脚本验证建窗存活、无 CRITICAL；CSD 拖动、portal 文件对话框、菜单定位需人工 |
| T3 | 编码样例 | ⚠️ 部分 | ✅ | 脚本验证逐个打开不崩溃；识别正确性需人工核对状态栏与内容 |
| T4 | 二进制拦截 | ⚠️ 部分 | ✅ | 脚本验证 ELF/PNG/ZIP 打开后进程存活；弹窗文案与“内容不变”需人工 |
| T5 | 大文件 | ⚠️ 部分 | ✅ | 脚本生成样例并验证不崩溃；确认框/拒绝框/高亮提示需人工 |
| T6 | 查找替换 | ❌ | ✅ | 无 CLI 入口，需人工操作（Ctrl+F / Ctrl+H） |
| T7 | 保存/另存为 | ❌ | ✅ | 需人工：UTF-16/GBK 保存后编码保持、原子写、未保存确认 |
| T8 | 编码切换 | ❌ | ✅ | 需人工：状态栏切换编码、“以其他编码重新打开” |
| T9 | GSV5 高亮 | ⚠️ 部分 | ✅ | `test-highlight` 覆盖语言/scheme/降级逻辑；着色观感需人工 |
| T10 | 编辑基础 | ❌ | ✅ | 撤销重做、fcitx5 IME（Wayland text-input-v3）、未保存标记 |
| T11 | 状态栏/多标签/设置 | ❌ | ✅ | 行列/选区、多标签互不干扰、设置持久化、关于框 |
| T12 | 性能/内存 | ⚠️ 部分 | ✅ | 脚本采样峰值 RSS；冷启动/加载耗时与编码检测耗时需单独测量 |
| T13 | Wine/Windows | ✅（说明） | — | `run-wine.sh` 仅输出路线说明，本期无 PE 产物 |

### 性能测量方法（T12 / NFR）

| 指标 | 目标 | 测量方式 |
|---|---|---|
| 冷启动 → 可交互 | ≤ 1.0 s | `time GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte`，窗口出现即可输入 |
| 10 MiB 加载 | ≤ 1 s | 打开 `gen-large.sh` 生成的 16MiB.txt，用秒表/屏幕录制计时 |
| 64 KiB 编码检测 | < 5 ms | 由 WP-1 `test-encoding` 内部计时断言 |
| 8 KiB 二进制判定 | < 1 ms | 由 WP-1 `test-binary` 内部计时断言 |
| 峰值内存 | ≤ 2× 文件大小 + 视图开销 | `run-linux.sh` 第 7 节 `/proc/<pid>/status` 的 `VmRSS` 采样 |

基线参考：GTK4 空窗口约 78 MB RSS（属框架固定成本，见 `docs/research/toolchain-env.md`）。

## 已知构建契约问题（WP-4 记录，需对应工作包修正）

| 问题 | 影响 | 建议修正 |
|---|---|---|
| `src/main.vala` 使用 `Posix.setlocale (Posix.LC_ALL, "")` | valac 报 `The name 'Posix' does not exist`；加 `--pkg posix` 后仍报 `setlocale' does not exist in the context of 'Posix'`（Vala 0.56 的 `posix.vapi` 未导出 `setlocale`） | 改用 GLib 自带的 `Intl.setlocale (GLib.LocaleCategory.ALL, "")`，无需额外 `--pkg`（已验证可编译运行）。属 WP-3 源文件，WP-4 不改动 |

## 已知不适用项（如实记录）
1. **本期无 Windows 产物**：`run-wine.sh` 只输出路线说明。Wine 无法运行 Linux ELF；
   本机无 mingw GTK4 工具链，不构建 PE。
2. **Wine ≠ Windows 兼容**：即使后续产出 PE，Wine 也只能验证功能层面；
   渲染、IME、DPI、主题必须 Windows 真机验证。
3. **GUI 冒烟判据是“存活”**：脚本用 `timeout` 启动应用并观察是否被杀（返回 124/143）
   或提前崩溃，无法判断像素、着色、对话框文案是否正确。
4. **portal 文件对话框**依赖桌面 portal 服务；无 portal 时 `Gtk.FileDialog` 行为可能不同。
5. **niri 窗口列表确认**为尽力而为：若 `niri msg windows` 不可用则 SKIP。

## 环境要求

- Linux + Wayland（niri 或任意 Wayland 合成器）；XWayland 可作为兜底。
- Vala ≥ 0.56、Meson ≥ 1.2、Ninja、gcc。
- GTK4 ≥ 4.10、GtkSourceView5 ≥ 5.10（含系统 `gtksourceview-5.vapi`）、可选 libuchardet ≥ 0.0.8。
- `timeout`（coreutils）、`awk`、`df`、`stat` 等基础工具。
