# TextE 技术栈与构建环境调研

> 调研对象：TextE（GPLv3，轻量高性能纯文本编辑器，GTK4 + Vala，Linux/Wayland 优先，Windows 10+ 后续）
> 调研日期：2026-12-03
> 调研方式：本机命令实测（Arch 系 CachyOS）+ 上游发布页 / 官方文档核对
> 约束：本报告不安装任何软件、不写项目代码；所有"建议安装"仅为文字建议。

> **后续状态（2026-12-07）**：调研时唯一硬缺口 `gtksourceview5` 已由另一环境 Agent 安装（5.22.0）；项目已完成 M1–M4 构建与测试，结果见 `docs/TEST-REPORT.md`。本报告保留调研时的实测记录，不回溯改写。

---

## 0. 摘要（TL;DR）

| 结论 | 说明 |
|---|---|
| 能否立即开发 | **可以**。`gcc + valac 0.56.19 + meson 1.12.1 + GTK 4.24.2` 全链路已实测跑通（编译、链接、Wayland 下真实建窗、GResource + CSS 加载均通过） |
| 唯一硬缺口 | `gtksourceview5` 未安装（当前只装了 GTK3 版的 `gtksourceview4`，对 GTK4 项目完全无用）。若最终选 GtkSourceView 方案，需装 `gtksourceview5` |
| 编码检测 | `uchardet 0.0.8` 与 `ICU 78.3` 均已装且实测可用；但 **Vala 绑定需自带 vapi**（Arch 未打包 `vala-extra-vapis`，官方 vapi 已实测可编译可运行） |
| Windows | 本机**没有** mingw GTK4 工具链，Arch 仓库也不提供 mingw 版 GTK4；**Wine 无法运行 Linux 构建的 ELF**（实测 `wine: failed to open`），因此"用 Wine 跑 Linux 构建来简易测试 Windows"这条路走不通，必须产出 PE 构建（MSYS2 UCRT64 或 CI）后再用 Wine 冒烟 |
| 风格取向 | 用户明确要"标准 GTK4 前端风格 + 简约流畅"，且要覆盖 Windows/Wine，**倾向纯 GTK4 + 自写 CSS**，不引入 libadwaita（最终由规划阶段定） |

---

## A. 本机环境审计（实测）

### A.1 系统与会话

```text
$ cat /etc/os-release
NAME="CachyOS Linux"
PRETTY_NAME="CachyOS"
ID=cachyos
ID_LIKE=arch
BUILD_ID=rolling

$ echo $XDG_SESSION_TYPE   → wayland
$ echo $WAYLAND_DISPLAY    → wayland-1
$ echo $DISPLAY            → :0            （XWayland 可用）
$ echo $XDG_CURRENT_DESKTOP → niri
$ niri --version           → niri 26.04 (8ed0da4)
```

要点：

- **CachyOS = Arch 系滚动发行版**，包名与 Arch 完全一致（`pacman`），因此后文安装建议直接给 Arch 包名。
- **确实运行在 Wayland 上**（niri，Smithay 系平铺合成器），且有 XWayland 兜底。
- niri **不支持服务端窗口装饰（SSD）**，GTK4 应用必须自带 CSD（见 B.7）。
- 硬件：20 核 CPU / 15 GiB 内存 / 显示器 1920×1200 @ scale=1；`GSK` 实测使用 **Vulkan 渲染器**。

### A.2 工具链版本（逐条实测输出）

```text
$ valac --version        → Vala 0.56.19
$ meson --version        → 1.12.1
$ ninja --version        → 1.13.2
$ gcc --version          → gcc (GCC) 16.2.1 20261122
$ pkg-config --version   → 3.0.11
$ wine --version         → wine-11.23 (Staging)
$ gtk4-builder-tool      → /usr/bin/gtk4-builder-tool（存在）
$ glib-compile-resources → /usr/bin/glib-compile-resources（存在）
$ gtk4-demo              → 未找到（gtk4-demos 包未安装）
$ x86_64-w64-mingw32-gcc → 未找到
$ wine64                 → 未找到（Wine 11 为单一 wine 二进制，正常）
$ winegcc                → /usr/bin/winegcc（存在，可产 PE）
$ blueprint-compiler     → 未找到（仓库有 0.22.2）
$ vapigen                → /usr/bin/vapigen (0.56.19)
$ desktop-file-validate  → 可用
$ appstreamcli           → 可用
$ gdb / valgrind         → 均可用
```

`pacman -Q` 相关包：

```text
gcc 16.2.1+r501+g4c5507b1d4e9-1     vala 0.56.19-2.1
gtk4 1:4.24.2-1.1                   libadwaita 1:1.10.0-1.1
gtksourceview4 4.8.4-2.1            （注意：是 GTK3 版，非 5）
glib2 2.90.2-1.1                    icu 78.3-1.1
meson 1.12.1-2                      ninja 1.13.2-3.1
uchardet 0.0.8-4.1                  wine-staging 11.23-1.1
```

### A.3 库版本（pkg-config 实测）

| 库 | pkg-config 名 | 实测版本 | 状态 |
|---|---|---|---|
| GTK4 | `gtk4` | **4.24.2** | ✅ 已装 |
| GtkSourceView 5 | `gtksourceview-5` | — | ❌ **未装**（`pkg-config` 报 not found） |
| GtkSourceView 4 | （libgtksourceview-4.so） | 4.8.4 | ⚠️ 已装但是 GTK3 版，GTK4 项目不可用 |
| libadwaita | `libadwaita-1` | **1.10.0** | ✅ 已装 |
| GLib / GIO / GObject | `glib-2.0` `gio-2.0` `gobject-2.0` | **2.90.2** | ✅ 已装 |
| Pango / Cairo | `pango` `cairo` | 1.58.2 / 1.18.6 | ✅ |
| uchardet | `uchardet` | **0.0.8** | ✅ 已装（头文件在 `/usr/include/uchardet/uchardet.h`，**不是** `/usr/include/uchardet.h`） |
| ICU | `icu-uc` `icu-i18n` | **78.3** | ✅ 已装（`/usr/include/unicode/ucsdet.h` 存在） |
| libxml2 | `libxml-2.0` | 2.15.4 | ✅ |

`pkg-config --cflags gtk4` 输出正常，包含 `-I/usr/include/gtk-4.0 ... -I/usr/include/glib-2.0` 等；`--libs gtk4` 含 `-lgtk-4 ... -lvulkan -lgraphene-1.0`。

### A.4 Vala 绑定可用性实测

Vala 的 vapi 搜索路径实测为：

```text
/usr/share/vala-0.56/vapi/     ← vala 包自带（gtk4.vapi、gtk4-wayland.vapi、gtk4-x11.vapi 都在这里）
/usr/share/vala/vapi/          ← 第三方库自带的 vapi（libadwaita-1.vapi 由 libadwaita 包安装到这里）
```

逐个验证结果：

| 绑定 | 实测结果 |
|---|---|
| `gtk4.vapi` | ✅ 存在，17200 行，由 vala 包提供；覆盖到 `since = "4.22"` |
| `gtk4-wayland.vapi` / `gtk4-x11.vapi` | ✅ 存在（`pkg-config gtk4-wayland` → 4.24.2） |
| `libadwaita-1.vapi` | ✅ 存在（由 libadwaita 包安装），实测 `valac --pkg libadwaita-1` 编译通过，运行打印 `adw 1.10` |
| `gtksourceview-5.vapi` | ❌ **不存在**。实测 `valac --pkg gtksourceview-5` → `error: Package 'gtksourceview-5' not found`。该 vapi 由 `gtksourceview5` 包提供（Arch 包文件清单确认含 `/usr/share/vala/vapi/gtksourceview-5.vapi`） |
| `gtksourceview-4.vapi` | ⚠️ 存在（`/usr/share/vala/vapi/gtksourceview-4.vapi`），但对应的是 **GTK3 版** gsv4，GTK4 项目用不了；`gtksourceview-2.0.vapi` 也在，同样是历史遗留 |

**GTK4 vapi 的版本滞后实测（重要）**：本机 GTK 是 4.24.2，但 `gtk4.vapi` 只覆盖到 4.22 API。实测缺失项：

```text
Gtk.EnumList              MISSING   (4.24 新增)
Gtk.SvgWidget             MISSING   (4.24 新增)
Gtk.InputInterceptor      MISSING   (4.24 新增)
Gtk.TextBuffer.get_complete_text()  MISSING (4.24 新增)
```

已存在且够用的：`Gtk.FileDialog`、`Gtk.AlertDialog`、`Gtk.FontDialog`、`Gtk.Text`、`Gtk.Inscription`、`Gtk.ColumnView`、`Gtk.ListView`、`Gtk.PopoverMenu`、`Gtk.Svg`。

> 结论：**做记事本用不到 4.24 那几个新 API**，vapi 滞后不构成阻塞；但若想用 4.24 新控件，需等 Vala 上游重新生成 vapi，或自己用 `vapigen` 从 `/usr/share/gir-1.0/Gtk-4.0.gir` 生成（GIR 里已有 `version="4.24"` 的 52 处标注，`Gtk.EnumList`/`Gtk.SvgWidget` 均在）。

**uchardet 的 Vala 绑定**：Arch 未打包 `vala-extra-vapis`（`pacman -Ss vala-extra` 无结果）。上游 `GNOME/vala-extra-vapis` 提供官方 `uchardet.vapi`（`UcharDet.Classifier`）。实测：把该 vapi 放进项目 `vapi/` 目录 + `valac --vapidir=vapi --pkg uchardet` 可编译可运行，输出 `charset=UTF-8`；但会产生 `incompatible-pointer-types` 警告（因 `uchardet_t` 是 `struct uchardet *`，`[Compact]` 映射成二级指针），**功能无影响，仅噪音**，可自行改写 vapi 消除。

### A.5 冒烟测试（真实编译 + 真实运行）

**① C + GTK4**

```c
printf("GTK %d.%d.%d\n", ...); gtk_init_check();
```

```text
$ gcc t.c -o t $(pkg-config --cflags --libs gtk4)   → COMPILE_OK
$ ./t
GTK 4.24.2
gtk_init_check -> TRUE
display=GdkWaylandDisplay
```

**② Vala + GTK4（直接 valac）**

```text
$ valac --pkg gtk4 v.vala -o vprobe    → 编译成功（仅 G_APPLICATION_FLAGS_NONE 弃用警告）
$ ./vprobe
vala-gtk4 bindings OK, gtk 4.24
```

**③ Meson + Ninja + Vala（标准工程）**

```meson
project('probe', 'vala', 'c', version: '0.1', meson_version: '>=1.0')
gtk = dependency('gtk4', version: '>=4.10')
executable('mprobe', 'main.vala', dependencies: [gtk])
```

```text
Run-time dependency gtk4 found: YES 4.24.2
Vala compiler for the host machine: valac 0.56.19
[3/3] Linking target mprobe
$ ./build/mprobe → meson+vala ok: gtk 4.24.2
```

**④ 带 GResource + CSS 的完整骨架**（更接近真实项目结构，已实测通过）

```text
meson.build + data/resources.gresource.xml + data/style.css + src/main.vala
$ meson setup build && ninja -C build   → [6/6] Linking target texte-probe
$ ./build/texte-probe                   → resources + css ok
```

**⑤ Wayland 下真实建窗 + CSD**

```text
$ ./winprobe → display=wayland-1
$ ./csd     → headerbar attached, csd supported by compositor: close,minimize,maximize:
$ ./scaleprobe → monitor: 1920x1200 scale=1
```

**⑥ Gtk.FileDialog（4.10+ 新 API，走 portal）**

```text
$ ./fdprobe → timeout waiting for dialog (portal may be showing)
```

即对话框正常弹出（无人工点击所以超时退出），未崩溃。系统 portal 状态：

```text
xdg-desktop-portal 1.22.1 / -gnome 51.0 / -gtk 1.15.3 均已在 D-Bus 上运行
/usr/share/xdg-desktop-portal/niri-portals.conf: default=gnome;gtk;
```

**⑦ 其他环境细节**

```text
LANG=zh_CN.UTF-8
gtk-theme-name=adw-gtk3-dark, prefer-dark=true, font=Inter 10
fc-match monospace → simsun.ttc "新宋体"（注意：默认等宽字体会落到宋体，需在 CSS 里显式指定）
fc-list :lang=zh → 102 条；Noto Sans Mono CJK SC 可用
fcitx5 + fcitx5-gtk 已装；GTK_IM_MODULE 为空（Wayland 下 GTK4 走 text-input-v3，这是正确配置）
wl-copy / wl-paste 可用
```

### A.6 性能与资源实测（为"轻量高性能"提供基线）

**Gtk.TextBuffer 装载耗时（Vala + GTK4，Vulkan 渲染器）**

| 场景 | 耗时 |
|---|---|
| 1 MB / 10,811 行 | 6.0 ms |
| 5 MB / 54,051 行 | 29.4 ms |
| 10 MB / 108,101 行 | 57.6 ms |
| 20,000 行（1.92 MB，中文混排） | 11.8 ms |
| 100,000 行（纯 ASCII） | 26.9 ms |
| 2 MB **单行**（无换行） | 16.5 ms |
| 全缓冲区 `apply_tag`（100k 行） | ~0.0 ms（区间标记是 O(1) 级） |

**内存（VmRSS）**

| 场景 | RSS |
|---|---|
| 空 GTK4 窗口（Label） | **78 MB** |
| 100k 行文本 + ScrolledWindow | **107 MB**（+29 MB 文本） |

> 基线结论：GTK4 空壳约 78 MB，这是 GTK4 + Vulkan + 字体栈的固定成本，无法靠代码优化掉；文本本身开销约 0.3 KB/行，很轻。启动到窗口可交互 < 1 s。

**编码检测实测（同一批样本，三种方案对比）**

样本：GBK 98 B / Big5 85 B / Shift-JIS 100 B / EUC-KR 95 B / Latin-1 73 B（均约 30 个汉字或字符的"短文本"，比真实文件更苛刻）

| 样本 | uchardet 0.0.8 | ICU 78.3（detectAll 首选，置信度） | 纯 GLib 试转换（GB18030 优先） |
|---|---|---|---|
| GBK 中文（98 B） | **GB18030** ✅ | **GB18030 (100)** ✅ | GB18030 ✅ |
| Big5 繁体（85 B） | **BIG5** ✅ | **Big5 (100)** ✅ | GB18030 ❌ |
| Shift-JIS 日文（100 B） | **SHIFT_JIS** ✅ | **Shift_JIS (100)** ✅ | GB18030 ❌ |
| EUC-KR 韩文（95 B） | **UHC** ✅（UHC 即 CP949 超集） | **EUC-KR (100)** ✅ | GB18030 ❌ |
| Latin-1 西文（73 B，含 é à û） | **ISO-8859-1** ✅ | ISO-8859-1 (72) ✅ | WINDOWS-1252 ⚠️（可接受） |
| 纯 ASCII（20 B） | ASCII ✅ | ISO-8859-1 (27) ⚠️ | ASCII ✅ |
| UTF-8 中文 | UTF-8 ✅ | UTF-8 ✅ | UTF-8 ✅ |
| UTF-8 BOM | UTF-8 ✅ | — | UTF-8 ✅ |
| UTF-16LE BOM | UTF-16 ✅ | — | 需先查 BOM |

**超短样本会翻车（必须知道）**：

| 样本 | 长度 | uchardet |
|---|---|---|
| GBK "中文测试" | 8 B | ❌ **KOI8-R** |
| GBK "这是一个中文测试文本" | 20 B | GB18030 ✅ |
| Big5 "中文測試文字" | 12 B | ❌ WINDOWS-1252 |
| Shift-JIS "日本語テスト" | 12 B | SHIFT_JIS ✅ |
| EUC-KR "한국어테스트" | 12 B | UHC ✅ |

**速度（20 次取平均，C 直接调用，排除进程启动开销）**

| 文件 | uchardet 0.0.8 | ICU 78.3 `detectAll` |
|---|---|---|
| 98 B（短样本） | 0.03 ms | 0.05 ms |
| 1.2 MB GBK | **0.97 ms** | 22.1 ms |
| 12 MB GBK | **9.03 ms** | 215.4 ms |
| 前 64 KiB 采样 | **0.11 ms** | 2.35 ms |

> uchardet 比 ICU 快 **20 倍以上**且内存占用极小，这是选它的第二个理由。采样 64 KiB 后耗时降到 0.1 ms，可放在打开文件的主线程上同步执行。

另外：`g_utf8_validate` 校验 1.5 MB 约 **1.3 ms**；自写"NUL + 控制字符比例"扫描 2.3 MB 采样 8 KiB 仅 **0.01 ms**。

### A.7 Wine 与交叉编译现状（关键结论）

**① Wine 只能跑 PE，跑不了 Linux ELF（实测）**

```text
$ printf '#include <stdio.h>\nint main(void){printf("hello from PE\\n");return 0;}\n' > w.c
$ winegcc w.c -o w.exe && wine ./w.exe
hello from PE                      ← PE 正常

$ gcc hello.c -o helloelf && wine ./helloelf
wine: failed to open "./helloelf"  (rc=53)   ← ELF 失败
```

> 因此用户说的"已提供 Wine 兼容运行来简易测试"**不能理解为"用 Wine 跑 Linux 构建产物"**。正确做法：产出 Windows PE 构建后，用 Wine 做冒烟。Wine 11.23 staging + `winegcc` 在位，但本机没有 mingw 版 GTK4 头文件/库，所以连"手工 winegcc 链 GTK4"也做不到。

**② 交叉工具链**

```text
$ x86_64-w64-mingw32-gcc → 未安装
$ pacman -Ss mingw-w64-gcc → cachyos-extra-v3/mingw-w64-gcc 16.2.0-2.1（仓库有）
$ pacman -Ss 'mingw-w64-gtk4' → 0 条（Arch 不提供 mingw 版 GTK4！）
```

> 即：装了 mingw-gcc 也**没有** mingw 版 GTK4/GtkSourceView/libadwaita 可链接，交叉编译 GTK4 应用需要自己把整个 GTK 栈交叉编译一遍，不现实。

**③ MSYS2 侧包版本（联网核实，2026-11 数据）**

| 包 | 版本 | 仓库 |
|---|---|---|
| `mingw-w64-gtk4` | **4.24.2-1** | ucrt64 / clang64 / clangarm64 |
| `mingw-w64-gtksourceview5` | **5.22.0-1** | ucrt64 / clang64 / clangarm64 |
| `mingw-w64-libadwaita` | **1.10.0-2** | ucrt64 / clang64 / clangarm64 |
| `mingw-w64-vala` | **0.56.19-3** | ucrt64 / clang64 / mingw64 |
| `mingw-w64-uchardet` | **0.0.8-2** | ucrt64 / clang64 / clangarm64 |

> MSYS2 的 `MINGW64` 环境已被官方标记弃用（2026-10 公告），新项目应统一用 **UCRT64**。这与本机 GTK 4.24.2 版本完全对齐，Windows 侧不会出现版本错配。

### A.8 已具备 / 缺失清单

**✅ 已具备（可直接开工）**

| 项 | 版本 |
|---|---|
| Vala 编译器 | 0.56.19（= 上游当前稳定版） |
| GTK4 开发包（头文件 + 库 + vapi + GIR） | 4.24.2（= 上游当前稳定版） |
| GLib/GIO/GObject | 2.90.2 |
| libadwaita（含 vapi） | 1.10.0 |
| meson / ninja / gcc | 1.12.1 / 1.13.2 / 16.2.1 |
| uchardet（库 + 头 + pkg-config） | 0.0.8 |
| ICU（含 ucsdet） | 78.3 |
| GResource / gschema / gettext 工具链 | 齐全 |
| Wayland 会话 + portal + 输入法 + CJK 字体 | 齐全 |
| Wine（仅 PE 冒烟用） | 11.23 staging |

**❌ 缺失 / 不足**

| 缺失项 | 影响 | 建议（Arch/CachyOS 包名，**不执行安装**） |
|---|---|---|
| `gtksourceview5` | 无法使用 GtkSourceView 5（语法高亮 + 主题） | `sudo pacman -S gtksourceview5`（5.22.0-1，约 5.7 MiB） |
| `gtk4-demos` | 没有 `gtk4-demo` 控件画廊可参考 | `sudo pacman -S gtk4-demos`（可选） |
| `blueprint-compiler` | 不能用 `.blp` 声明式 UI（纯代码/XML 不受影响） | `sudo pacman -S blueprint-compiler`（0.22.2，可选） |
| `vala-extra-vapis` | Arch 无此包 → uchardet 无现成 vapi | 不装，**项目内 vendor 一个 ~20 行 vapi**（已实测可用） |
| `x86_64-w64-mingw32-gcc` | 无法交叉编译 PE | 可装 `mingw-w64-gcc`，但**没有 mingw GTK4**，装了也编不了 GTK 应用 → 不建议现在装 |
| mingw 版 GTK4 / GtkSourceView / libadwaita | Windows 原生构建能力为零 | 后续在 Windows 上用 **MSYS2 UCRT64** 原生构建，或 GitHub Actions `msys2/setup-msys2` |
| 默认等宽字体为"新宋体" | 代码/等宽显示会很难看 | 无需装包，在应用 CSS 里显式指定 `Noto Sans Mono CJK SC` 等 |

---

## B. 技术栈调研

### B.1 GTK4 与 Vala 的当前版本、绑定成熟度与常见坑

**版本（2026-12-03 核实）**

| 组件 | 最新稳定 | 开发中 | 本机 |
|---|---|---|---|
| GTK | **4.24.2**（2026-11-23） | 4.25.1（2026-11-20） | 4.24.2 ✅ |
| Vala | **0.56.19**（LTS：0.56.17） | main | 0.56.19 ✅ |
| GtkSourceView | **5.22.0**（2026-09-18） | 5.23.0 | 未装 |
| libadwaita | **1.10.0**（2026-09-14） | 1.11.alpha | 1.10.0 ✅ |
| GLib | **2.90.2** | 2.91 | 2.90.2 ✅ |
| ICU | **78.3** | — | 78.3 ✅ |
| uchardet | 0.0.8（2022-12，最后一次提交 2025-08） | — | 0.0.8 ✅ |

GTK 4.24 的主要变化（对本项目有用的部分）：Wayland `ext-background-effect`（毛玻璃背景）、text-input v3.2、**分数缩放对齐到物理像素**（4.24 的 "snapping"，对 HiDPI 文字锐度有实质提升）、新的原生 SVG 引擎（`GtkSvg`）、尊重"减少动效"设置、frame-clock 精度改进。

**绑定成熟度**：GTK4 的 Vala 绑定由 Vala 项目用 `vapigen` 从 GIR 自动生成，**是官方维护的一等公民**，覆盖 GTK4 全部主要 API。实测 `--pkg gtk4` 编译运行无碍。

**常见坑（逐条给出对策）**

1. **vapi 落后于 GTK 次版本**。本机 GTK 4.24.2 / vapi 到 4.22，`Gtk.EnumList`、`Gtk.SvgWidget`、`Gtk.TextBuffer.get_complete_text()` 都不可见。→ 对策：只用 ≤4.22 API；或 `vapigen` 自建 vapi；或直接写少量 C 辅助函数。
2. **vapi 搜索路径有两个**：`/usr/share/vala-0.56/vapi`（vala 包）和 `/usr/share/vala/vapi`（第三方库）。自己 vendor 的 vapi 要用 `--vapidir=` 或 meson `add_project_arguments('--vapidir=' + ...)` 显式加入，否则 `--pkg` 找不到。
3. **弃用警告噪音**：`GLib.ApplicationFlags.FLAGS_NONE` 已弃用 → 用 `DEFAULT_FLAGS`；GTK 弃用 API 在 Vala 里会成片报警，建议 `--disable-warnings` 只对特定文件，不要全局关。
4. **非 GObject 的 C 库绑定容易出指针类型警告**（如 uchardet 的 `[Compact]`）。功能正常，但建议自己调 vapi 的 `cname` 消警告。
5. **`--target-glib`**：meson 里加 `vala_args: ['--target-glib=2.76']`（或与项目最低 GLib 对齐），避免生成依赖过新 GLib 的代码。
6. **`Gtk.Application` 单例**：务必用 `Gtk.Application` + `activate` 信号，而不是 `Gtk.init` + 裸窗口，否则桌面集成（单实例、D-Bus 激活、`Gtk.FileDialog` 的 parent）都会出问题。
7. **Vala 的 `async/await` 与 GTK 回调**：`Gtk.FileDialog.open.begin(...)` + `open.end(res)` 是标准写法；不要在主线程 `join`。

### B.2 GtkSourceView 5 评估：用它还是自绘？

**事实**

- 版本 5.22.0（稳定），`meson.build` 声明依赖 **GTK4 ≥ 4.17**、**GLib ≥ 2.76**，另需 libxml2、pcre2；Arch 包安装体积 **5.7 MiB**，许可证 **LGPL-2.1-or-later**（与 GPLv3 兼容）。本机 GTK 4.24.2 满足要求。（注：master 分支已抬到 GTK ≥ 4.25，对应尚未发布的 5.23。）
- 自带 **182 个 `.lang` 语言定义**、**13 套配色方案**（Adwaita、Adwaita-dark、classic、cobalt、kate、oblivion、solarized 等），以及 `GtkSource.Buffer`（带撤销/重做）、`GtkSource.View`（行号、当前行高亮、括号匹配、缩进引导线）、`GtkSource.FileLoader/FileSaver`、`GtkSource.Encoding`（63 种编码枚举）。
- **它的"编码自动检测"不是统计检测**：`FileLoader` 按 `gtk_source_encoding_get_default_candidates()` 给出的候选列表（默认 `['UTF-8', 'CURRENT', 'ISO-8859-15', 'UTF-16']`，中文环境翻译里可加 GB18030）逐个**尝试解码**，第一个成功者胜出。这对 GBK/Big5/Shift-JIS 的区分能力很弱，**不能替代 uchardet**。
- **大文件性能是已知痛点**：上游在 `FileLoader` 里加了阈值策略（默认 **32 MiB / 单行 65,536 字符 / 750,000 行**，超出时发 `decide-policy` 信号让应用决定是否继续），社区也普遍采用"文件超过 0.5~2 MB 就关高亮"的做法。GtkSourceView 的高亮是正则上下文状态机，逐行推进，长行/大文件会显著吃 CPU。
- **Vala 用法**（vapi 由 gtksourceview5 包提供，`--pkg gtksourceview-5`）：

```vala
var buffer = new GtkSource.Buffer (null);
var view   = new GtkSource.View.with_buffer (buffer);
view.show_line_numbers = true;
view.monospace = true;

var lm = GtkSource.LanguageManager.get_default ();
buffer.language = lm.get_language ("c");           // 或按 content-type 猜

var sm = GtkSource.StyleSchemeManager.get_default ();
buffer.style_scheme = sm.get_scheme ("Adwaita-dark");

// 大文件兜底
if (size > 2 * 1024 * 1024) buffer.highlight_syntax = false;
```

- `.lang` 是 XML（v2.0 格式），自定义语言放 `~/.local/share/gtksourceview-5/language-specs/` 或随应用 GResource 打包；样式 scheme 是 CSS 风格 XML，放 `styles/`。

**方案对比**

| 维度 | GtkSourceView 5 | 自绘（Gtk.TextView + TextTag + 正则） |
|---|---|---|
| 开发量 | 极低（几十行接上就有 182 种语言） | 中（每种语言要写规则；10~20 种常见格式约 1~2 周） |
| 依赖/体积 | +5.7 MiB，+libxml2/pcre2 | 0 额外依赖 |
| 配色能力 | 13 套现成 scheme，可自定义 | 完全自控，但主题要自己设计 |
| 大文件 | 需要手动关高亮兜底，否则卡 | 可只对**可视区域**着色，天然可控 |
| 编码检测 | 弱（候选试解码） | 自选（uchardet / 自研） |
| Windows/Wine | MSYS2 有 5.22.0，可用；Wine 下未见阻断性问题 | 零风险 |
| 许可证 | LGPL-2.1+ ✅ | 自有 GPLv3 ✅ |
| 与"纯文本编辑器、无插件"定位 | 库不是插件，不违背 | 更"纯粹" |

**推荐**：**v1 采用 GtkSourceView 5**。理由：需求里"对各种文本类型可以提供基本的配色显示"隐含**格式覆盖面**要求，自研很难在短期内覆盖 182 种；5.7 MiB 对桌面应用可接受；LGPL 与 GPLv3 兼容；MSYS2 有现成包，Windows 路线不被阻断。**但必须加两条硬约束**：(a) 文件 > 2 MiB 或单行 > 32K 字符时自动 `highlight_syntax = false` 并提示；(b) 编码检测**不用** GtkSourceView 的候选机制，改用 uchardet + 自研快路径（见 B.3）。
若规划阶段判定"极致轻量/零额外依赖"优先级更高，则退化为自绘方案，但应把语言支持明确限制在"常见十几种"并写进需求边界。

### B.3 编码自动检测方案对比

**候选方案**

| 方案 | 原理 | 体积 | 许可证 | Vala 绑定 | GBK/GB18030 | Big5 | Shift-JIS | EUC-KR | Latin-1 | 备注 |
|---|---|---|---|---|---|---|---|---|---|---|
| **uchardet 0.0.8** | Mozilla Universal Charset Detector 移植：多 prober + **字符频率表**（GB2312Freq / Big5Freq / JISFreq / EUCKR 等） | 0.2 MiB | **MPL-1.1 / GPL-2.0+ / LGPL-2.1+ 三许可**（源码头明示，可选 GPL2+ → 与 GPLv3 兼容） | ❌ 需 vendor vapi（上游 `vala-extra-vapis` 有，实测可用） | ✅ GB18030 | ✅ | ✅ | ✅ UHC | ✅ | 实测短样本也会翻车；**无 confidence API**（0.0.8 未导出） |
| **ICU 78.3** `ucsdet` | 统计 + 语言模型，`ucsdet_detectAll` 给 0~100 置信度 | 数十 MiB（数据表） | Unicode-3.0（GPL 兼容） | ❌ 无 vapi，需自写或走 GIR | ✅ | ✅ | ✅ | ✅ | ✅ | 精度最高（实测 CJK 100 分），但太重，与"轻量"冲突 |
| **GLib `g_convert`/`g_iconv`** | 无检测能力，只能"试解码"；Linux 下走 glibc iconv（实测 **1180** 种编码），Windows 下走内置 `win_iconv.c`（含 CP936/GBK/BIG5/EUC-KR/shift_jis/GB18030） | 0（已在 GLib 内） | LGPL-2.1+ | ✅ 原生 | ✅ | ✅ | ✅ | ✅ | ✅ | **不能单独做检测**：GB18030 几乎接受任意字节序列，实测"GB18030 优先试解码"会把 Big5/SJIS/EUC-KR 全部误判成 GB18030 |
| **自研启发式** | BOM + `g_utf8_validate` + 字节区间/频率打分 | 0 | 自有 | ✅ | 需频率表 | 需频率表 | 需频率表 | 需频率表 | 可 | 实测：BOM/UTF-8/ASCII 100% 正确；**GBK vs Big5 仅靠首字节区间会混淆**（实测 GBK 被判成 BIG5），必须引入频率表 |

**实测数据**见 A.6 两张表。核心结论：

1. **快路径能覆盖 95%+ 的真实文件**：BOM 检查（UTF-8/UTF-16LE/BE/UTF-32）→ 全 ASCII 判定 → `g_utf8_validate`。这几步在 1.5 MB 文件上合计 < 2 ms，且零依赖。
2. **慢路径必须用频率统计**（uchardet 的做法），纯区间启发式不够。GBK 与 Big5 的首字节范围（0xA1–0xF7）高度重叠，只有频率表能分开。
3. **GB18030 不能作为"第一个试解码候选"**，因为它几乎是 UTF-8 之外的"万能容器"。
4. **Latin-1 vs CP1252** 本质不可判定（同一字节在两种编码下都合法），只能靠 uchardet 的 SBCS prober 给倾向，并**必须提供手动切换**。
5. **短文本（< 32 字节）任何统计方案都不可靠**，产品上应表现为"默认 UTF-8 + 允许用户改编码重开"，而不是硬猜。

**推荐架构（三层）**

```text
第 0 层  BOM 直判（UTF-8/UTF-16/UTF-32）           —— 零成本，绝对可靠
第 1 层  全 ASCII → ASCII；g_utf8_validate 通过 → UTF-8   —— 覆盖绝大多数现代文件
第 2 层  uchardet 检测（只喂前 64 KiB 采样）        —— 处理 GBK/Big5/SJIS/EUC-KR/Latin-1
第 3 层  用户手动指定编码 + "以其他编码重新打开"     —— 兜底，必做
```

**附带建议**：保存时**默认沿用打开时的编码**（不要偷偷转 UTF-8），并在状态栏显示当前编码 + 换行符（LF/CRLF），这是文本编辑器的基本预期。`GtkSource.FileSaver` 已内置这套逻辑（`GtkSource.Encoding` 63 种），若采用 GtkSourceView 可直接复用；若自绘，用 `GLib.convert` 即可。

**许可证提示（对 GPLv3 项目很关键）**：uchardet 的发行版元数据只写 `MPL-1.1`，而 **MPL-1.1 单独与 GPL 不兼容**；但其源码文件头明确写着 `Version: MPL 1.1/GPL 2.0/LGPL 2.1` 三选一，可按 **GPL-2.0-or-later** 使用，从而与 GPLv3 兼容。落地时应在 `COPYING`/`README` 里注明"uchardet 按 GPL-2.0+ 条款使用"，避免合规争议。

### B.4 二进制文件判定（打开即弹窗拒绝）

**通行做法**

- **Git**：取前 **8000 字节**，只要出现 `NUL (0x00)` 就判为二进制（`buffer_is_binary`）。简单、极快、误判率低。
- **更稳的组合**：采样前 8 KiB → ① 先查 BOM（UTF-16/32 文本天然含 `0x00`，必须先排除）→ ② 有 `NUL` 判二进制 → ③ 统计控制字符比例（`0x00–0x08`、`0x0E–0x1F`、`0x7F`），超过 **10%~30%** 判二进制 → ④ 其余按文本处理。

**本机实测**

| 样本 | 前 8 KiB 中 NUL 数 | 控制字符占比 | 判定 |
|---|---|---|---|
| 纯文本 | 0 | 0.0% | TEXT ✅ |
| GBK 文本 | 0 | 0.0% | TEXT ✅ |
| ELF（`/usr/bin/gcc`） | 5078 | 68.2% | BINARY ✅ |
| bash（`/usr/bin/bash`） | 大量 | 高 | BINARY ✅ |
| "文本 + NUL" | ≥1 | 16.7% | BINARY ✅（符合预期） |

耗时：2.3 MB 文件只扫前 8 KiB → **0.01 ms**，完全可忽略。

**落地建议**

```vala
bool looks_binary (uint8[] head) {
    // 0) BOM 优先：UTF-16/32 文本含 NUL，不能误杀
    if (has_utf16_or_utf32_bom (head)) return false;
    int ctrl = 0;
    foreach (var b in head) {
        if (b == 0x00) return true;
        if (b < 0x09 || (b > 0x0D && b < 0x20) || b == 0x7F) ctrl++;
    }
    return (double) ctrl / head.length > 0.30;
}
```

产品行为：命中即弹 `Gtk.AlertDialog`（"这是二进制文件，TextE 不支持编辑"），提供"取消"（默认）与"仍以文本方式打开"（可选，风险自负）。**不要**直接静默拒绝，否则用户遇到误判会很恼火。

### B.5 Meson 构建 GTK4 + Vala 项目的标准结构

```text
texte/
├── meson.build
├── meson_options.txt
├── src/
│   ├── meson.build
│   ├── main.vala
│   ├── application.vala
│   ├── window.vala
│   └── editor-page.vala
├── data/
│   ├── meson.build
│   ├── org.texte.TextE.desktop.in
│   ├── org.texte.TextE.metainfo.xml
│   ├── icons/org.texte.TextE.svg
│   ├── style.css
│   ├── resources.gresource.xml
│   └── schemas/org.texte.TextE.gschema.xml
├── po/                       # gettext
└── vapi/                     # 自备 vapi（如 uchardet.vapi）
```

顶层 `meson.build` 骨架（已按本机实测通过的写法整理）：

```meson
project('texte', 'vala', 'c',
  version: '0.1.0',
  meson_version: '>= 1.2',
  default_options: ['warning_level=2', 'werror=false'])

gnome = import('gnome')
i18n  = import('i18n')

# 版本下限：GTK 4.10 起有 Gtk.FileDialog；4.22 起 vapi 全覆盖
gtk_dep = dependency('gtk4', version: '>= 4.10')
glib_dep = dependency('glib-2.0', version: '>= 2.76')
gio_dep  = dependency('gio-2.0', version: '>= 2.76')

# 可选：语法高亮
gsv_dep  = dependency('gtksourceview-5', version: '>= 5.10', required: get_option('syntax'))

# 自备 vapi 目录
vapi_dir = meson.current_source_dir() / 'vapi'
add_project_arguments('--vapidir=' + vapi_dir, language: 'vala')

subdir('src')
subdir('data')
subdir('po')
```

`src/meson.build`：

```meson
texte_sources = files(
  'main.vala', 'application.vala', 'window.vala', 'editor-page.vala',
  'encoding-detector.vala', 'binary-check.vala',
)

texte_deps = [gtk_dep, glib_dep, gio_dep]
if gsv_dep.found()
  texte_deps += gsv_dep
  texte_sources += 'highlight-gsv.vala'
else
  texte_sources += 'highlight-basic.vala'
endif

executable('texte', texte_sources + resources,
  dependencies: texte_deps,
  vala_args: ['--target-glib=2.76'],
  install: true)
```

要点清单：

- `dependency('gtk4')` 即可，无需手写 `c_args`/`link_args`，pkg-config 全包。
- GResource：`gnome.compile_resources('texte-resources', 'resources.gresource.xml', source_dir: '.', c_name: 'texte')`，Vala 侧 `new Gtk.CssProvider(); provider.load_from_resource("/org/texte/TextE/style.css")`（本机实测通过）。
- GSchema：`gnome.compile_schemas()` + 安装到 `$datadir/glib-2.0/schemas`，否则运行时报 "Settings schema not installed"。
- 桌面文件：`i18n.merge_file()` + `desktop-file-validate`。
- 自备 vapi：`--vapidir` + `--pkg uchardet`，并把 `uchardet.vapi` 提交进仓库（不要依赖发行版是否打包 `vala-extra-vapis`）。
- 调试构建：`meson setup build --buildtype=debug`；性能构建：`--buildtype=release`（Vala 会跟着开 `-O2`）。

### B.6 Windows 10+ 支持路线

**GTK4 官方 Windows 支持现状**：Win32 后端是官方维护的 GDK 后端（`docs.gtk.org/gtk4/windows.html`），编译 GTK 时在 Windows 上默认启用。官方推荐两条路：**MSYS2** 或 **gvsbuild**（MSVC）。

**路线对比**

| 路线 | 可行性 | 优点 | 缺点 |
|---|---|---|---|
| **MSYS2 UCRT64 原生构建**（推荐） | ★★★★★ | gtk4 4.24.2 / gsv5 5.22.0 / libadwaita 1.10.0 / vala 0.56.19 / uchardet 0.0.8 全都有；版本与本机完全对齐 | 需在 Windows 上装 MSYS2；打包要自己收 DLL（或用 `ntldd` 递归拷） |
| gvsbuild（MSVC） | ★★★☆☆ | 产出可用 Visual Studio 消费的库 | 与 Vala 工具链配合麻烦；构建时间长 |
| Linux 交叉编译（mingw-w64） | ★☆☆☆☆ | 单机全流程 | **Arch 不提供 mingw 版 GTK4**，需自行交叉编译整个 GTK 栈；不现实 |
| Wine 跑 Linux 构建 | ✗ | — | **实测不可行**：`wine ./helloelf` → `wine: failed to open`（Wine 只执行 PE） |

**因此当前阶段的正确姿势**

1. **主战场放 Linux/Wayland**，本机环境已完全就绪。
2. Windows 侧：在 Windows 机器（或 CI）用 MSYS2 UCRT64 构建，命令形如：

```bash
# 在 MSYS2 的 UCRT64 shell 里执行（原生构建，不需要 --cross-file）
pacman -S mingw-w64-ucrt-x86_64-gtk4 \
          mingw-w64-ucrt-x86_64-gtksourceview5 \
          mingw-w64-ucrt-x86_64-vala \
          mingw-w64-ucrt-x86_64-toolchain base-devel
meson setup build --buildtype=release
ninja -C build
```

3. **Wine 的定位要改**：它只能用来**冒烟测试 MSYS2 产出的 `.exe`**，不能验证 Linux 构建。Wine 下的已知注意点：字体渲染走 FreeType 与 Windows 不一致、IME 行为不同、Vulkan/D3D 转译可能触发 GTK 的 GL 回退（可用 `GSK_RENDERER=cairo` 对比排查）、文件对话框在 Wine 里没有真实 portal（会退化为 GTK 自带 chooser）。
4. **CI 建议**：GitHub Actions 用 `msys2/setup-msys2@v2` + `msystem: UCRT64`，产出 zip（exe + 必要 DLL + `share/glib-2.0/schemas` + `share/icons`），这一步天然完成"Windows 端后续接手"的交接。

### B.7 Wayland 下的 GTK4 注意事项

| 主题 | 结论 / 做法 |
|---|---|
| **窗口装饰（CSD）** | niri 不支持 SSD，GTK4 必须自带 CSD。用 `Gtk.HeaderBar`（或 `Gtk.WindowControls` + 自绘标题栏）。实测 `gtk_decoration_layout = "close,minimize,maximize:"`，`Gtk.HeaderBar` 挂载正常。**不要**假设 `gtk_window_set_decorated(false)` 后还能拖动——需要用 `Gtk.WindowHandle` 包住自定义标题区。 |
| **剪贴板** | 用 `Gdk.Display.get_default().get_clipboard()`，`read_text_async()` 是**异步**的（Wayland 下必须异步，否则可能拿到空）；`set_text()` 同步即可。实测 vapi 中 `read_text_async` / `set_text` 均可用。 |
| **文件对话框** | 用 **`Gtk.FileDialog`**（4.10 起），`Gtk.FileChooserDialog` 已弃用。它走 XDG Portal；本机 portal 齐全（`xdg-desktop-portal` 1.22.1 + gnome/gtk 后端，`niri-portals.conf` 默认 `gnome;gtk`），实测能弹出。注意：portal 对话框是**异步**的，且在没有 portal 的极简环境里会退化为 GTK 内建 chooser（功能仍可用）。 |
| **输入法** | Wayland 下 GTK4 走 `text-input-v3`（GTK 4.24 支持到 v3.2），**不要**设 `GTK_IM_MODULE=fcitx`（本机该变量为空，是正确状态；设了反而会走 XIM/ibus 桥接出问题）。fcitx5 + fcitx5-gtk 已装，实测可用。 |
| **分数缩放** | GTK 4.24 已做物理像素对齐；本机 scale=1。若用户 1.5x 缩放，文字锐度会比 4.22 前明显好。不要自己做 `scale_factor` 补偿。 |
| **全局菜单 / 托盘** | Wayland 无全局菜单；托盘需 StatusNotifier（libappindicator），本项目不需要，别做。 |
| **窗口位置** | Wayland 不允许应用指定窗口坐标，`gtk_window_move` 无效；会话恢复（GTK 4.26 才计划）暂不可用，别承诺"记住窗口位置"。 |
| **截图/录屏** | 需走 portal（`org.freedesktop.portal.Screenshot`），本项目不需要。 |
| **字体** | 本机 `fc-match monospace` 落到"新宋体"，务必在 CSS 里显式指定等宽字体族（`"Noto Sans Mono CJK SC", "JetBrains Mono", monospace`），否则中文等宽显示会很难看。 |
| **深色模式** | 本机 `prefer-dark=true`、主题 `adw-gtk3-dark`。应用应同时准备亮/暗两套 CSS，或用 `Gtk.Settings.gtk_application_prefer_dark_theme` + `Adw.StyleManager`（若用 libadwaita）。纯 GTK4 可用 `Gtk.Settings` 的 `gtk-theme-name` 变化信号做切换。 |

### B.8 "标准 GTK4 前端风格"：纯 GTK4 vs libadwaita

**两者的实质区别**

| 维度 | 纯 GTK4（Adwaita 默认主题） | libadwaita 1.10 |
|---|---|---|
| 定位 | 通用跨平台工具包 | GNOME HIG 的"现代 GNOME 应用"构件库 |
| 额外依赖 | 无 | +5.3 MiB（LGPL-2.1+） |
| 典型控件 | `Gtk.HeaderBar`、`Gtk.Notebook`、`Gtk.PopoverMenu`、`Gtk.AlertDialog`、`Gtk.ListView/ColumnView` | 上述 + `Adw.TabView/TabBar`、`Adw.ToastOverlay`、`Adw.Banner`、`Adw.StatusPage`、`Adw.PreferencesWindow`、`Adw.AboutDialog`、`Adw.ToolbarView`、自适应断点 |
| 观感 | 中性、跟随系统主题，Windows 下不违和 | 强 GNOME 风格；在 Windows 上会"很 GNOME" |
| Windows/Wine | 风险最低（就是 GTK 自带主题） | 可构建（1.10 用 `ministream` 替换了 libappstream，正是为了改善 Windows/MSVC 构建），MSYS2 有 1.10.0；但社区普遍反馈"Windows 上稳定性/打磨不如 Linux" |
| 主题可定制性 | 高（CSS 全开放） | 较低（libadwaita 有意限制应用改主题，鼓励跟随系统） |
| 暗色模式 | 需自己接 `Gtk.Settings` | `Adw.StyleManager` 自动跟随 |
| 与"简约美观流畅" | 完全可以做到（自写 ~200 行 CSS） | 开箱即现代，但"GNOME 味"重 |

**倾向性建议（最终由规划阶段决定）**

- 用户原话是"**使用标准的 GTK4 前端风格**，以简约美观流畅为先"，且明确要覆盖 **Windows 10+**、当前还要用 **Wine 冒烟**。
- 因此**倾向：纯 GTK4 + 自写精简 CSS**。理由：(1) 零额外依赖，Windows/Wine 风险最低；(2) 记事本的 UI 复杂度低（一个 HeaderBar + 菜单 + 一个 TextView + 状态栏），`Gtk.HeaderBar`/`Gtk.PopoverMenu`/`Gtk.AlertDialog` 完全够用，用不上 `Adw.TabView` 这类重控件；(3) "标准 GTK4 风格"字面上就是 GTK 自带 Adwaita 主题。
- **反方意见（记录在案）**：若规划阶段确定要做多标签页、偏好设置页、About 对话框、Toast 提示，libadwaita 能省很多代码且观感更"2026 年"；此时应选 libadwaita 1.10，并**在 Windows 上单独做一轮验收**（尤其是 CSD 阴影、字体、暗色切换）。
- **折中方案**：架构上把 UI 层与编辑器核心解耦，先纯 GTK4 落地；若后续要换 libadwaita，只改视图层。

### B.9 许可证兼容性（GPLv3 项目）

| 依赖 | 许可证 | 与 GPLv3 | 说明 |
|---|---|---|---|
| GTK4 | LGPL-2.1-or-later | ✅ | 动态链接无争议 |
| GtkSourceView 5 | LGPL-2.1-or-later | ✅ | 动态链接 |
| libadwaita | LGPL-2.1-or-later | ✅ | 动态链接 |
| GLib/GIO | LGPL-2.1-or-later | ✅ | |
| uchardet | MPL-1.1 / GPL-2.0+ / LGPL-2.1+（三选一） | ⚠️→✅ | **必须显式选择 GPL-2.0+ 分支**（MPL-1.1 单独与 GPL 不兼容）；建议在 README 注明 |
| ICU | Unicode-3.0（+BSD 片段） | ✅ | Unicode 许可证与 GPL 兼容 |
| Wine | LGPL-2.1+ | 仅开发工具，不随产品分发 | 无影响 |

### B.10 推荐结论与风险登记

**推荐技术栈**

```text
语言      Vala 0.56.19（上游当前稳定版，本机已具备）
UI        GTK 4.24.2（纯 GTK4，Adwaita 默认主题 + 自写 CSS）
高亮      GtkSourceView 5.22.0（需安装 gtksourceview5；>2 MiB 自动关高亮）
编码      BOM → ASCII/UTF-8 快路径 → uchardet（前 64 KiB 采样）→ 手动覆盖
二进制    NUL(前 8 KiB) + 控制字符比例 > 30%，BOM 优先排除 UTF-16/32
构建      Meson 1.12.1 + Ninja + gcc 16.2.1
平台      Linux/Wayland 优先；Windows 用 MSYS2 UCRT64 原生构建，Wine 仅冒烟
```

**风险登记**

| 风险 | 等级 | 缓解 |
|---|---|---|
| `gtksourceview5` 未装，选型未定 | 中 | 一条 `pacman -S` 可解；或走自绘分支 |
| uchardet 无发行版 vapi | 低 | 仓库内 vendor ~20 行 vapi（已实测） |
| uchardet 短文本误判 | 中 | 三层架构 + 手动切换编码；状态栏显示编码 |
| GtkSourceView 大文件卡顿 | 中 | 阈值关高亮（2 MiB / 32K 单行）+ 提示 |
| GTK4 vapi 滞后（4.24 新 API 不可见） | 低 | 只用 ≤4.22 API；必要时 `vapigen` 自建 |
| Wine 无法验证 Linux 构建 | 高（认知风险） | 明确"Wine 只测 PE"；Windows 构建走 MSYS2/CI |
| 默认等宽字体是宋体 | 低 | CSS 显式指定字体族 |
| GPLv3 合规 | 低 | uchardet 按 GPL-2.0+ 使用并在文档注明 |

### B.11 参考链接

- GTK 4.24 发布目录：https://download.gnome.org/sources/gtk/4.24/
- GTK4 文档（含 `Gtk.FileDialog`）：https://docs.gtk.org/gtk4/ ；https://docs.gtk.org/gtk4/class.FileDialog.html
- GTK on Windows 官方说明：https://docs.gtk.org/gtk4/windows.html
- GTK 4.24 发布报道：https://www.phoronix.com/news/GTK-4.24-Released
- GTK 开发博客（SVG/snapping）：https://blog.gtk.org/
- Vala 官网（当前稳定版 0.56.19 / LTS 0.56.17）：https://vala.dev/
- Vala 发布目录：https://download.gnome.org/sources/vala/
- GtkSourceView 发布目录（5.22.0）：https://download.gnome.org/sources/gtksourceview/
- GtkSourceView 5 文档：https://gnome.pages.gitlab.gnome.org/gtksourceview/gtksourceview5/
- GtkSourceView 语言定义教程：https://gnome.pages.gitlab.gnome.org/gtksourceview/gtksourceview5/lang-tutorial.html
- GtkSourceFileLoader（含 32 MiB / 750k 行阈值）：https://gnome.pages.gitlab.gnome.org/gtksourceview/gtksourceview5/class.FileLoader.html
- libadwaita 1.10 发布目录：https://download.gnome.org/sources/libadwaita/1.10/
- libadwaita 1.10 发布说明（ministream/Windows 改善）：https://nyaa.place/blog/libadwaita-1-10/
- libadwaita 文档：https://gnome.pages.gitlab.gnome.org/libadwaita/doc/main/
- uchardet 项目（已迁至 freedesktop）：https://www.freedesktop.org/wiki/Software/uchardet/ ；https://gitlab.freedesktop.org/uchardet/uchardet
- uchardet 官方 Vala 绑定：https://github.com/GNOME/vala-extra-vapis/blob/master/uchardet.vapi
- ICU 字符集检测：https://unicode-org.github.io/icu/userguide/conversion/detection.html
- MSYS2 GTK4 包：https://packages.msys2.org/base/mingw-w64-gtk4
- MSYS2 新闻（MINGW64 弃用，转 UCRT64）：https://www.msys2.org/news/
- gvsbuild：https://github.com/wingtk/gvsbuild
- Meson Vala 支持：https://mesonbuild.com/Vala.html
- Arch XDG Desktop Portal 说明：https://wiki.archlinux.org/title/XDG_Desktop_Portal
- Git 二进制判定（前 8000 字节 NUL）：https://git-scm.com/docs/gitattributes
