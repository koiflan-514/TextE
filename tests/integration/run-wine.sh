#!/usr/bin/env bash
# tests/integration/run-wine.sh —— Windows 路线（说明性脚本，本期不实际构建）
# Copyright (C) 2026 TextE contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# ⚠️ 重要前提（SPEC §6、PLAN §0）
#   本期（v1）只交付 Linux / Wayland。Windows 仅提供“后续路线文档”：
#   **不做 mingw 交叉编译，不产出 Windows 构建产物**。
#
#   本机（Arch Linux）虽安装了 Wine，但：
#     1. Wine 无法运行 Linux ELF，只能运行 Windows PE；
#     2. 本机没有 mingw-w64 的 GTK4 / GtkSourceView5 / Vala 工具链；
#     3. 因此本期不存在可被 Wine 执行的 texte.exe。
#   脚本因此默认只打印路线说明并跳过，**不会假装 Wine 通过等于 Windows 兼容**。
#
# 用法：
#   ./tests/integration/run-wine.sh                       # 打印路线说明并跳过
#   TEXTE_EXE=/path/to/texte.exe ./tests/integration/run-wine.sh   # 有 PE 时才真跑冒烟
#
# 退出码：0 = 已跳过或无失败；1 = Wine 冒烟失败。

set -uo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
TEXTE_EXE=${TEXTE_EXE:-"$ROOT_DIR/build-win/src/texte.exe"}
WINE=${WINE:-wine}
SMOKE_SECONDS=${SMOKE_SECONDS:-8}

say()  { printf '%s\n' "$1"; }
head1() { printf '\n== %s ==\n' "$1"; }

head1 "Windows 路线说明（本期不交付）"

cat <<'EOF'
TextE v1 交付范围仅 Linux / Wayland。Windows 10+ 为“后续路线”，
本期不做 mingw 交叉编译、不产出 Windows 产物、不做发布级质量承诺。

后续落地步骤（按顺序）：

1) 在 Windows 上使用 MSYS2 UCRT64 环境原生构建（不是交叉编译）
     pacman -S --needed \
       mingw-w64-ucrt-x86_64-toolchain \
       mingw-w64-ucrt-x86_64-gtk4 \
       mingw-w64-ucrt-x86_64-gtksourceview5 \
       mingw-w64-ucrt-x86_64-libuchardet \
       mingw-w64-ucrt-x86_64-vala \
       mingw-w64-ucrt-x86_64-meson \
       mingw-w64-ucrt-x86_64-ninja
     meson setup build-win --buildtype=release --prefix=/ucrt64
     ninja -C build-win
     meson install -C build-win
   要求：GTK4 ≥ 4.10、GtkSourceView5 ≥ 5.10，版本与 Linux 侧对齐。

2) 用 Wine 做功能冒烟（仅限 PE，不能替代真机）
   Wine 能验证：启动、打开/保存、编码识别与保持、快捷键、查找替换。
   Wine 不能验证（必须 Windows 真机）：
     - 文本渲染质量与字体回退（DirectWrite / GDI）
     - 输入法（IME）与候选窗定位
     - DPI 缩放与多显示器
     - 系统主题、窗口阴影、任务栏集成
   ⚠️ Wine 通过 ≠ Windows 兼容。

3) 平台差异只出现在三处，全部由 TextE.Platform 封装
     - 默认换行（Linux LF / Windows CRLF）与默认编码
     - 渲染器：Windows 早期默认 GSK_RENDERER=cairo，
       规避 GTK 4.20+ 在 Win32 上的 EGL 回归
     - 字体与主题（等宽字体族显式指定，避免回落到宋体）

4) 已知不可移植项（本期明确不做）
     - X11 专有 API（本项目从未使用）
     - Wayland 专有行为（CSD 由 GTK 自绘，Windows 上同样适用）
     - 全局快捷键 / 系统托盘（Out of scope）
EOF

head1 "本机检查"

if ! command -v "$WINE" >/dev/null 2>&1; then
    say "未找到 wine，跳过。"
    exit 0
fi
say "wine：$("$WINE" --version 2>/dev/null || echo '版本未知')"

if [ ! -f "$TEXTE_EXE" ]; then
    say "未找到 PE 产物：$TEXTE_EXE"
    say ""
    say "结论：本期无 Windows 构建产物（预期）。已跳过 Wine 冒烟。"
    say "如需测试，请先在 MSYS2 UCRT64 中按上述步骤构建，"
    say "然后执行：TEXTE_EXE=/path/to/texte.exe $0"
    exit 0
fi

# ---------------------------------------------------------------------------
# 以下仅在明确提供 PE 时执行
# ---------------------------------------------------------------------------
head1 "Wine 冒烟（仅功能层面）"

if ! file "$TEXTE_EXE" | grep -qi "PE32"; then
    say "错误：$TEXTE_EXE 不是 Windows PE 文件，Wine 无法运行。"
    exit 1
fi

LOG_DIR=${LOG_DIR:-"$ROOT_DIR/tests/integration/out"}
mkdir -p "$LOG_DIR"
LOG="$LOG_DIR/wine-smoke.log"
FAIL=0

say "启动 texte.exe 并观察 ${SMOKE_SECONDS}s（日志：tests/integration/out/wine-smoke.log）"
timeout -s TERM "$SMOKE_SECONDS" "$WINE" "$TEXTE_EXE" >"$LOG" 2>&1
rc=$?
if [ "$rc" -eq 124 ] || [ "$rc" -eq 143 ]; then
    say "  [PASS] 进程存活到超时，未崩溃"
elif grep -qiE "Unhandled exception|page fault|err:module" "$LOG"; then
    say "  [FAIL] Wine 日志出现异常，详见 $LOG"
    FAIL=1
else
    say "  [WARN] 进程提前退出（返回码 $rc），需人工确认是否为正常退出"
fi

say ""
say "以下项目 Wine 无法验证，必须 Windows 真机："
say "  渲染 / IME / DPI / 主题 / 任务栏集成"
say "Wine 冒烟通过不代表 Windows 兼容（SPEC §6）。"

[ "$FAIL" -eq 0 ] || exit 1
exit 0
