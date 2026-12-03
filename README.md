# TextE

TextE 是一个**轻量、纯粹的纯文本编辑器**（记事本定位），使用 **GTK4 + Vala** 编写，
以 **GPL-3.0-or-later** 发布。

- 不做插件、不做 IDE 功能、不做富文本渲染。
- 打开即用、启动快、内存有界、行为可预期。
- **安全第一**：拒绝打开二进制文件；不做截断加载；不静默转码。

## 功能概览

| 能力 | 说明 |
|---|---|
| 多标签多文档 | `Gtk.Notebook` 承载多个编辑页，标签独立保存编码/换行/修改状态 |
| 语法配色 | **GtkSourceView 5** 作为显示控件与高亮引擎，使用系统自带全量 language-specs |
| 编码识别 | 自建四步流水线：BOM → 严格 UTF-8 → uchardet(64 KiB) → 候选编码试解码 |
| 编码切换 | 状态栏点击切换编码 / “以其他编码重新打开” |
| 二进制拦截 | 三级判定（MIME 否决 / NUL + 多字节修正 / 控制字符比例），命中即弹窗拒绝 |
| 大文件策略 | ≤8 MiB 直接开；8–64 MiB 确认后开；>64 MiB 拒绝；超长行/超大文件自动关高亮 |
| 保存 | 沿用原编码/BOM/换行；原子写（临时文件 + rename） |
| 查找替换 | 顶部 `Gtk.SearchBar` 非模态查找条 |
| 平台 | **本期交付 Linux / Wayland**；Windows 仅路线文档（见下） |

**关键边界**：GtkSourceView5 **只**负责“显示 + 高亮”。
文件加载、编码识别、二进制判定、保存全部由 TextE 自建层完成，
**不使用** `GtkSource.FileLoader` / `GtkSource.FileSaver` / `GtkSource.Encoding`。

## 依赖

运行期：

| 依赖 | 版本 | 说明 |
|---|---|---|
| GTK4 | ≥ 4.10 | UI 框架（只用 ≤ 4.22 的 API） |
| GLib / GIO / GObject | ≥ 2.76 | 基础库 |
| GtkSourceView 5 | ≥ 5.10 | 显示与高亮引擎 |
| libuchardet | ≥ 0.0.8 | **可选**（默认启用）编码统计检测 |

构建期：Vala ≥ 0.56、Meson ≥ 1.2、Ninja、gcc（或 clang）。

Arch Linux 安装示例：

```sh
sudo pacman -S --needed base-devel vala meson ninja gtk4 gtksourceview5 uchardet
```

> 若系统缺少 `gtksourceview-5.vapi`（多数发行版的 gtksourceview5 包自带），
> 需要由 `vapigen` 从 `GtkSource-5.gir` 生成后放到 `vapi/gtksourceview-5.vapi`。
> Arch 上该文件由 `vala` 包与 `gtksourceview5` 共同提供，通常无需处理。

## 构建

```sh
meson setup build --buildtype=release
ninja -C build
```

开发期构建（带调试符号、更快迭代）：

```sh
meson setup build
ninja -C build
```

> **并行开发期提示**：源文件尚未全部就位时，`meson setup` 仍会成功——
> 构建系统按文件存在性守卫，缺失的源只跳过、不报错（`meson setup` 输出里会列出
> “尚未就位的源文件”）。等对应文件落地后执行 `meson setup --reconfigure build`
> 再 `ninja -C build` 即可纳入编译。
>
> 同理，`meson compile -C build texte-pot`（抽取翻译模板）在 `po/POTFILES.in`
> 中列出的源文件尚未全部就位时会因 xgettext 找不到文件而失败，这是预期行为，
> 不影响正常构建与测试。

### 运行

GSettings schema 在开发期尚未安装，需要显式指向构建目录：

```sh
GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte
```

打开文件：

```sh
GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte path/to/file.txt
```

### 测试

```sh
meson test -C build --print-errorlogs
```

全链路集成测试（构建 + 单元测试 + Wayland 冒烟 + 编码/二进制样例）：

```sh
./tests/integration/run-linux.sh
```

大文件样例生成：

```sh
./tests/integration/gen-large.sh          # 生成到 /tmp/opencode/texte-large/
```

详见 `tests/integration/README.md`。

## 构建选项

| 选项 | 默认 | 说明 |
|---|---|---|
| `-Duchardet=true|false` | `true` | 启用 libuchardet 编码统计检测；库缺失时自动降级为候选编码试解码 |

```sh
meson setup build -Duchardet=false
```

降级时构建系统会定义 Vala 预处理宏 `UCHARDI=0`，源码中统一用
`#if UCHARDI` / `#if !UCHARDI` 判断（**不要写 `#if UCHARDI == 1`**，
Vala 预处理器对裸定义与 `=1` 的语义不同）。

另外，即使系统已安装 libuchardet，若 `vapi/uchardet.vapi` 尚未就位，
构建系统也会自动降级为 `UCHARDI=0` 并在 `meson setup` 输出警告——
否则 Meson 会追加 `--pkg uchardet`，让 valac 因找不到 Vala 绑定而
**整个编译单元失败**，阻塞所有源文件的编译。

## 平台范围与 Windows 路线

**本期（v1）只交付 Linux / Wayland**，在 niri + Wayland 下验证（XWayland 兜底可用）。

Windows 10+ **不在本期交付范围**，也不做 mingw 交叉编译。后续路线：

1. 在 Windows 上用 **MSYS2 UCRT64 原生构建**
   （`mingw-w64-ucrt-x86_64-{gtk4,gtksourceview5,vala,toolchain}`），版本与 Linux 侧对齐。
2. 产出 PE 后用 **Wine 冒烟**：仅验证启动、打开/保存、编码、快捷键、查找替换。
   **Wine 通过 ≠ Windows 兼容**——渲染、输入法（IME）、DPI 必须在 Windows 真机验证。
3. 平台差异集中在 `TextE.Platform`：默认换行（Linux LF / Windows CRLF）、
   默认编码、渲染器（Windows 早期默认 `GSK_RENDERER=cairo` 规避 GTK 4.20+ Win32 EGL 回归）、
   字体与主题。

`tests/integration/run-wine.sh` 目前只是**说明性脚本**：检测到 `texte.exe` 才跑 Wine 冒烟，
否则打印路线说明并跳过。

## 目录结构

```
TextE/
├── meson.build / meson_options.txt      构建定义
├── COPYING                              GPLv3 全文
├── docs/                                SPEC / PLAN / CONVENTIONS / 调研
├── src/
│   ├── main.vala application.vala window.vala page.vala platform.vala
│   ├── ui/        状态栏、查找条、编码/设置/确认对话框、菜单
│   ├── source/    GtkSourceView5 集成（语言、scheme、降级）
│   └── document/  文档核心（加载/保存/编码/二进制/限值）
├── data/          style.css、gresource、gschema、desktop、metainfo、图标
├── vapi/          项目自写的 vapi（uchardet）
├── po/            gettext（POTFILES.in / LINGUAS / en.po）
└── tests/
    ├── test-*.vala           单元测试（GLib.Test）
    ├── data/{encoding,binary} 编码/二进制样例
    └── integration/          run-linux.sh / run-wine.sh / gen-large.sh / README.md
```

## 许可证

TextE 以 **GNU General Public License v3.0 or later** 发布。
完整许可证文本见 [`COPYING`](COPYING)。

每个源文件均带 SPDX 头：

```vala
/* <文件名>
 *
 * Copyright (C) 2026 TextE contributors
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 * ...
 */
```

- Vala / C：`/* */` 块注释
- Meson / Shell / `.desktop.in`：`#` 注释
- XML / `.gschema.xml` / `.metainfo.xml` / `.gresource.xml`：`<!-- -->`

新建文件必须带 SPDX 头（`GPL-3.0-or-later`，**不是** `GPL-3.0-only`）。

### 第三方组件与许可

| 组件 | 许可证 | 使用方式 |
|---|---|---|
| GTK4 | LGPL-2.1-or-later | 动态链接 |
| GLib / GIO | LGPL-2.1-or-later | 动态链接 |
| GtkSourceView 5 | LGPL-2.1-or-later | 动态链接；**不打包**其语言包与 scheme，运行时用系统安装的资源 |
| **libuchardet** | MPL-1.1 / **GPL-2.0-or-later** / LGPL-2.1-or-later（三选一） | **动态链接，按 GPL-2.0-or-later 使用** |
| libxml2 / PCRE2 | MIT / BSD-3-Clause | 经 GtkSourceView 间接依赖 |

本项目**不**引入 libadwaita、libmagic、ICU、Web 引擎或任何 IDE/插件库。

## 文档

- `docs/SPEC.md` —— 功能规格与验收标准（FR/NFR、测试矩阵 T1–T13）
- `docs/PLAN.md` —— 架构、接口契约、构建方案、里程碑
- `docs/CONVENTIONS.md` —— 许可证、编码风格、目录与 Git 约定
