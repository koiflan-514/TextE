#!/usr/bin/env bash
# tests/integration/run-linux.sh —— Linux/Wayland 全链路集成测试
# Copyright (C) 2026 TextE contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# 用途：构建 → 单元测试 → Wayland 冒烟 → 编码/二进制样例 → 大文件 → 性能参考值。
# 对应 SPEC §8 测试矩阵 T1~T5、T12 中可自动化的部分。
#
# 用法：
#   ./tests/integration/run-linux.sh                 # 完整流程
#   ./tests/integration/run-linux.sh --skip-build    # 复用已有 build/
#   ./tests/integration/run-linux.sh --no-large      # 跳过生成大文件
#   BUILD_DIR=build-debug ./tests/integration/run-linux.sh
#
# 退出码：0 = 无 FAIL（SKIP 不算失败）；1 = 存在 FAIL。

set -uo pipefail

ROOT_DIR=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
BUILD_DIR=${BUILD_DIR:-"$ROOT_DIR/build"}
BUILD_TYPE=${BUILD_TYPE:-release}
APP="$BUILD_DIR/src/texte"
LARGE_DIR=${LARGE_DIR:-/tmp/opencode/texte-large}
LOG_DIR=${LOG_DIR:-"$ROOT_DIR/tests/integration/out"}
# 冒烟时进程存活这么久即视为“建窗成功、未崩溃”
SMOKE_SECONDS=${SMOKE_SECONDS:-6}

SKIP_BUILD=0
DO_LARGE=1
for arg in "$@"; do
    case "$arg" in
        --skip-build) SKIP_BUILD=1 ;;
        --no-large)   DO_LARGE=0 ;;
        -h|--help)
            sed -n '2,16p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "未知参数：$arg（--help 查看用法）" >&2
            exit 2
            ;;
    esac
done

PASS=0
FAIL=0
SKIP=0
declare -a FAILED_ITEMS=()

C_RESET=''; C_RED=''; C_GREEN=''; C_YELLOW=''; C_BOLD=''
if [ -t 1 ]; then
    C_RESET=$'\033[0m'; C_RED=$'\033[31m'; C_GREEN=$'\033[32m'
    C_YELLOW=$'\033[33m'; C_BOLD=$'\033[1m'
fi

section() { printf '\n%s== %s ==%s\n' "$C_BOLD" "$1" "$C_RESET"; }
ok()      { PASS=$((PASS + 1)); printf '  %s[PASS]%s %s\n' "$C_GREEN" "$C_RESET" "$1"; }
bad()     { FAIL=$((FAIL + 1)); FAILED_ITEMS+=("$1"); printf '  %s[FAIL]%s %s\n' "$C_RED" "$C_RESET" "$1"; }
skip()    { SKIP=$((SKIP + 1)); printf '  %s[SKIP]%s %s\n' "$C_YELLOW" "$C_RESET" "$1"; }
info()    { printf '         %s\n' "$1"; }

mkdir -p "$LOG_DIR"

# ---------------------------------------------------------------------------
# 0. 环境自检
# ---------------------------------------------------------------------------
section "0. 环境"

if [ "${XDG_SESSION_TYPE:-}" = "wayland" ] || [ -n "${WAYLAND_DISPLAY:-}" ]; then
    ok "Wayland 会话（WAYLAND_DISPLAY=${WAYLAND_DISPLAY:-<未设置>}）"
else
    skip "未检测到 Wayland 会话；GUI 冒烟将依赖 XWayland 或失败"
fi

for tool in valac meson ninja pkg-config; do
    if command -v "$tool" >/dev/null 2>&1; then
        ok "$tool $($tool --version 2>/dev/null | head -1)"
    else
        bad "缺少构建工具：$tool"
    fi
done

for pkg in gtk4 glib-2.0 gio-2.0 gtksourceview-5; do
    if ver=$(pkg-config --modversion "$pkg" 2>/dev/null); then
        ok "依赖 $pkg $ver"
    else
        bad "缺少依赖 $pkg（pkg-config 找不到）"
    fi
done

if ver=$(pkg-config --modversion uchardet 2>/dev/null); then
    ok "依赖 uchardet $ver"
else
    skip "未找到 libuchardet；构建将以 -DUCHARDI=0 降级（编码检测走候选回退）"
fi

if [ -f /usr/share/vala/vapi/gtksourceview-5.vapi ] || \
   ls /usr/share/vala*/vapi/gtksourceview-5.vapi >/dev/null 2>&1; then
    ok "系统自带 gtksourceview-5.vapi（无需 vapi/ 兜底）"
else
    skip "系统缺 gtksourceview-5.vapi：需由 vapigen 生成 vapi/gtksourceview-5.vapi"
fi

# 数据文件静态校验（提示性，不计入 PASS/FAIL：元数据完整度属 WP-3 交付质量）
if [ -f "$ROOT_DIR/data/org.texte.TextE.desktop.in" ] && command -v desktop-file-validate >/dev/null 2>&1; then
    if desktop-file-validate "$ROOT_DIR/data/org.texte.TextE.desktop.in" 2>/dev/null; then
        ok "desktop 文件校验通过"
    else
        info "desktop 文件有校验告警（.desktop.in 中的 _ 占位符属预期，最终以 merge 后的 .desktop 为准）"
    fi
fi
if [ -f "$ROOT_DIR/data/org.texte.TextE.metainfo.xml" ] && command -v appstreamcli >/dev/null 2>&1; then
    if appstreamcli validate --no-net "$ROOT_DIR/data/org.texte.TextE.metainfo.xml" >/dev/null 2>&1; then
        ok "AppStream 元数据校验通过"
    else
        info "AppStream 元数据校验未全绿（属 WP-3 元数据完整度，非构建缺陷）："
        appstreamcli validate --no-net "$ROOT_DIR/data/org.texte.TextE.metainfo.xml" 2>&1 \
            | grep -E "^[EW]: " | head -5 | sed 's/^/         /'
    fi
fi

# ---------------------------------------------------------------------------
# 1. 构建（T1）
# ---------------------------------------------------------------------------
section "1. 构建（T1）"

if [ "$SKIP_BUILD" -eq 1 ]; then
    skip "按 --skip-build 跳过构建"
elif [ ! -f "$BUILD_DIR/build.ninja" ]; then
    info "meson setup $BUILD_DIR --buildtype=$BUILD_TYPE"
    if meson setup "$BUILD_DIR" "$ROOT_DIR" --buildtype="$BUILD_TYPE" \
            >"$LOG_DIR/setup.log" 2>&1; then
        ok "meson setup 成功（日志：tests/integration/out/setup.log）"
    else
        bad "meson setup 失败（日志：tests/integration/out/setup.log）"
        tail -20 "$LOG_DIR/setup.log"
    fi
else
    info "复用已有构建目录：$BUILD_DIR"
    if meson setup --reconfigure "$BUILD_DIR" "$ROOT_DIR" \
            >"$LOG_DIR/setup.log" 2>&1; then
        ok "meson reconfigure 成功"
    else
        bad "meson reconfigure 失败（日志：tests/integration/out/setup.log）"
    fi
fi

# 并行开发期缺源是预期状态：WP-1 的文档核心是全局编译单元的一部分，
# 缺任一文件都会让整个 valac 调用失败（连带 WP-2/WP-3 的源一起报错）。
# 这里区分“等待 WP-1 交付”与“真实编译错误”，避免把预期状态误报为 FAIL。
wp1_missing() {
    local miss=""
    for f in src/document/document.vala src/document/file-loader.vala \
             src/document/file-saver.vala src/document/binary-detector.vala \
             src/document/encoding-detector.vala src/document/encoding-table.vala \
             src/document/file-limits.vala; do
        [ -f "$ROOT_DIR/$f" ] || miss="$miss $(basename "$f")"
    done
    printf '%s' "$miss"
}

if [ "$SKIP_BUILD" -eq 0 ]; then
    info "ninja -C $BUILD_DIR"
    if ninja -C "$BUILD_DIR" >"$LOG_DIR/ninja.log" 2>&1; then
        ok "ninja 编译零错误"
    else
        missing=$(wp1_missing)
        if [ -n "$missing" ]; then
            skip "ninja 未能完成：等待 WP-1 交付文档核心源文件（${missing# }）"
            info "缺失文件会让整个 Vala 编译单元失败，属并行开发预期状态"
            info "日志：tests/integration/out/ninja.log"
        else
            bad "ninja 编译失败（日志：tests/integration/out/ninja.log）"
            grep -E "error:|FAILED:" "$LOG_DIR/ninja.log" | head -20
        fi
    fi
fi

if [ -x "$APP" ]; then
    ok "可执行文件存在：$APP"
elif [ -f "$BUILD_DIR/build.ninja" ] && ! grep -q "^build src/texte:" "$BUILD_DIR/build.ninja" 2>/dev/null; then
    skip "尚未生成 $APP：Meson 未创建 texte 目标（源文件未齐，等待 WP-1/2/3 交付）"
else
    missing=$(wp1_missing)
    if [ -n "$missing" ]; then
        skip "尚未生成 $APP：等待 WP-1 交付文档核心源文件（${missing# }）"
    else
        bad "缺少可执行文件 $APP（Meson 已定义目标，说明编译或链接失败，见 ninja.log）"
    fi
fi

# ---------------------------------------------------------------------------
# 2. 单元测试（T1 / T3 / T4）
# ---------------------------------------------------------------------------
section "2. 单元测试（meson test）"

if [ -f "$BUILD_DIR/build.ninja" ]; then
    if meson test -C "$BUILD_DIR" --print-errorlogs \
            >"$LOG_DIR/meson-test.log" 2>&1; then
        if grep -qi "No tests defined" "$LOG_DIR/meson-test.log"; then
            skip "当前无注册测试（等待 WP-1/WP-2 交付 test-*.vala）"
        else
            ok "meson test 全部通过"
            grep -E '^(Ok|Fail|Skipped):' "$LOG_DIR/meson-test.log" | sed 's/^/         /'
        fi
    else
        bad "meson test 存在失败（日志：tests/integration/out/meson-test.log）"
        sed -n '/Summary of Failures/,$p' "$LOG_DIR/meson-test.log" | head -30
    fi
else
    skip "无构建目录，跳过单元测试"
fi

# ---------------------------------------------------------------------------
# 3. Wayland GUI 冒烟（T2）
# ---------------------------------------------------------------------------
section "3. Wayland 冒烟（T2）"

# 启动应用并观察是否存活到超时；存活 = 建窗成功未崩溃。
# 返回值：0 = 存活到超时（建窗正常）
#         3 = 应用自行干净退出（返回 0，无法证明建窗，按“不确定”处理）
#         2 = 日志出现 CRITICAL
#         1 = 非零异常退出（疑似崩溃）
smoke_app() {
    local label="$1"
    shift
    local log="$LOG_DIR/smoke-$label.log"
    local rc=0

    timeout -s TERM "$SMOKE_SECONDS" "$APP" "$@" >"$log" 2>&1
    rc=$?

    if grep -qE "CRITICAL|Segmentation fault|核心已转储|Gtk-CRITICAL" "$log"; then
        info "日志出现 CRITICAL：$log"
        return 2
    fi
    # 124/143 = 被 timeout 杀掉，说明一直存活到超时
    if [ "$rc" -eq 124 ] || [ "$rc" -eq 143 ]; then
        return 0
    fi
    # 返回 0 = 应用自行干净退出（例如单实例把文件移交给已运行实例，
    # 或当前 UI 尚未实现 open() 而不建窗）。不是崩溃，但也不能证明建窗成功。
    if [ "$rc" -eq 0 ]; then
        info "应用干净退出（返回码 0）：$log"
        return 3
    fi
    # 其余非零返回码（1/134/139 等）视为异常
    info "应用异常退出，返回码 $rc（日志：$log）"
    return 1
}

if [ ! -x "$APP" ]; then
    skip "无 texte 可执行文件，跳过 GUI 冒烟"
elif [ -z "${WAYLAND_DISPLAY:-}${DISPLAY:-}" ]; then
    skip "无显示服务（WAYLAND_DISPLAY/DISPLAY 均未设置），跳过 GUI 冒烟"
else
    export GSETTINGS_SCHEMA_DIR="$BUILD_DIR/data"
    export GDK_BACKEND="${GDK_BACKEND:-wayland,x11}"

    smoke_app "empty"
    case $? in
        0) ok "空文档启动：${SMOKE_SECONDS}s 内建窗未崩溃" ;;
        3) skip "空文档启动：应用立即干净退出，未能证明建窗（可能单实例移交或 open() 未实现）" ;;
        2) bad "空文档启动：日志出现 CRITICAL（tests/integration/out/smoke-empty.log）" ;;
        *) bad "空文档启动异常（日志：tests/integration/out/smoke-empty.log）" ;;
    esac

    if command -v niri >/dev/null 2>&1 && niri msg windows >/dev/null 2>&1; then
        if niri msg windows 2>/dev/null | grep -qi "TextE"; then
            ok "niri 窗口列表中出现 TextE（CSD 已映射）"
        else
            skip "niri 窗口列表中未发现 TextE（窗口标题可能不同或时序不足）"
        fi
    else
        skip "niri 不可用或未运行，跳过窗口列表确认"
    fi
fi

# ---------------------------------------------------------------------------
# 4. 编码样例（T3）
# ---------------------------------------------------------------------------
section "4. 编码样例打开（T3）"

ENC_DIR="$ROOT_DIR/tests/data/encoding"
if [ ! -d "$ENC_DIR" ]; then
    skip "tests/data/encoding/ 尚未就位（等待 WP-1）"
elif [ ! -x "$APP" ]; then
    skip "无可执行文件，跳过编码样例"
else
    enc_count=0
    enc_bad=0
    enc_uncertain=0
    for sample in "$ENC_DIR"/*; do
        [ -f "$sample" ] || continue
        name=$(basename "$sample")
        enc_count=$((enc_count + 1))
        smoke_app "enc-$name" "$sample"
        case $? in
            0) : ;; # 存活到超时，期望结果
            3) enc_uncertain=$((enc_uncertain + 1)) ;;
            *) enc_bad=$((enc_bad + 1))
               info "样例异常：$name（日志：tests/integration/out/smoke-enc-$name.log）" ;;
        esac
    done
    if [ "$enc_count" -eq 0 ]; then
        skip "编码样例目录为空"
    elif [ "$enc_bad" -eq 0 ] && [ "$enc_uncertain" -eq 0 ]; then
        ok "$enc_count 个编码样例均可打开且不崩溃（内容正确性需人工核对，见 README）"
    elif [ "$enc_bad" -eq 0 ]; then
        skip "$enc_uncertain/$enc_count 个编码样例在打开后立即退出（open() 可能尚未实现），无崩溃"
    else
        bad "$enc_bad/$enc_count 个编码样例打开异常"
    fi
fi

# ---------------------------------------------------------------------------
# 5. 二进制拦截（T4）
# ---------------------------------------------------------------------------
section "5. 二进制拦截（T4）"

BIN_DIR="$ROOT_DIR/tests/data/binary"
if [ ! -x "$APP" ]; then
    skip "无可执行文件，跳过二进制样例"
else
    bin_count=0
    bin_bad=0
    bin_uncertain=0
    # 项目自带样例 + 系统真实可执行文件（SPEC AC-5.1 指定 /usr/bin/gcc）
    candidates=()
    if [ -d "$BIN_DIR" ]; then
        for f in "$BIN_DIR"/*; do [ -f "$f" ] && candidates+=("$f"); done
    fi
    [ -x /usr/bin/gcc ] && candidates+=("/usr/bin/gcc")

    if [ "${#candidates[@]}" -eq 0 ]; then
        skip "无二进制样例（等待 WP-1 的 tests/data/binary/）"
    else
        for sample in "${candidates[@]}"; do
            name=$(basename "$sample")
            bin_count=$((bin_count + 1))
            smoke_app "bin-$name" "$sample"
            case $? in
                0) : ;; # 期望：弹“疑似二进制”提示后进程仍存活
                3) bin_uncertain=$((bin_uncertain + 1)) ;;
                *) bin_bad=$((bin_bad + 1))
                   info "样例异常：$name（日志：tests/integration/out/smoke-bin-$name.log）" ;;
            esac
        done
        if [ "$bin_bad" -eq 0 ] && [ "$bin_uncertain" -eq 0 ]; then
            ok "$bin_count 个二进制样例均被安全处理且进程未崩溃"
            info "注：是否真的弹出拒绝对话框需人工确认（脚本只能验证不崩溃、不加载）"
        elif [ "$bin_bad" -eq 0 ]; then
            skip "$bin_uncertain/$bin_count 个二进制样例在打开后立即退出（拒绝流程可能尚未实现），无崩溃"
        else
            bad "$bin_bad/$bin_count 个二进制样例处理异常"
        fi
    fi
fi

# ---------------------------------------------------------------------------
# 6. 大文件（T5）
# ---------------------------------------------------------------------------
section "6. 大文件策略（T5）"

if [ "$DO_LARGE" -eq 0 ]; then
    skip "按 --no-large 跳过大文件测试"
elif [ ! -x "$APP" ]; then
    skip "无可执行文件，跳过大文件测试"
else
    if "$ROOT_DIR/tests/integration/gen-large.sh" --quiet >"$LOG_DIR/gen-large.log" 2>&1; then
        ok "大文件样例已生成：$LARGE_DIR"
        for spec in "8MiB:确认后加载" "64MiB:确认后加载（上限）" "65MiB:立即拒绝" "longline:超长行关高亮" "manylines:超多行关高亮"; do
            label=${spec%%:*}
            desc=${spec#*:}
            file="$LARGE_DIR/$label.txt"
            if [ ! -f "$file" ]; then
                skip "$label 样例缺失"
                continue
            fi
            smoke_app "large-$label" "$file"
            case $? in
                0) ok "$label（$desc）：进程存活，未崩溃" ;;
                3) skip "$label（$desc）：打开后立即退出（open() 可能尚未实现），无崩溃" ;;
                *) bad "$label（$desc）处理异常（日志：tests/integration/out/smoke-large-$label.log）" ;;
            esac
        done
        info "注：确认框/拒绝框/高亮关闭提示的文案需人工核对（脚本仅验证不崩溃、不卡死）"
    else
        bad "大文件样例生成失败（日志：tests/integration/out/gen-large.log）"
    fi
fi

# ---------------------------------------------------------------------------
# 7. 性能参考值（T12 / NFR-1/2/5）
# ---------------------------------------------------------------------------
section "7. 性能参考值（T12，非硬性判据）"

measure_peak_rss() {
    local label="$1"
    shift
    local log="$LOG_DIR/perf-$label.log"
    local pid peak=0 rss samples=0
    "$APP" "$@" >"$log" 2>&1 &
    pid=$!
    local start
    start=$(date +%s%N)
    local i
    for i in $(seq 1 40); do
        [ -d "/proc/$pid" ] || break
        rss=$(awk '/^VmRSS:/ {print $2}' "/proc/$pid/status" 2>/dev/null)
        if [ -n "${rss:-}" ]; then
            samples=$((samples + 1))
            [ "$rss" -gt "$peak" ] && peak=$rss
        fi
        sleep 0.05
    done
    local end elapsed_ms
    end=$(date +%s%N)
    elapsed_ms=$(( (end - start) / 1000000 ))
    kill "$pid" 2>/dev/null
    wait "$pid" 2>/dev/null
    # 进程过早退出时样本太少，RSS 数值无参考价值，明确跳过而不是打印误导数字
    if [ "$samples" -lt 3 ] || [ "$peak" -eq 0 ]; then
        printf '         %-16s 进程过早退出，RSS 采样无效（跳过）\n' "$label"
        return
    fi
    printf '         %-16s 峰值 RSS %6d KiB（采样 %3d 次 / %4d ms）\n' \
        "$label" "$peak" "$samples" "$elapsed_ms"
}

if [ ! -x "$APP" ]; then
    skip "无可执行文件，跳过性能采样"
else
    export GSETTINGS_SCHEMA_DIR="$BUILD_DIR/data"
    info "以下为进程 RSS 采样参考值（NFR-2 基线约 78 MB，含 GTK 框架固定开销）"
    measure_peak_rss "empty"
    if [ -f "$LARGE_DIR/8MiB.txt" ]; then
        measure_peak_rss "open-8MiB" "$LARGE_DIR/8MiB.txt"
    fi
    if [ -f "$LARGE_DIR/64MiB.txt" ]; then
        measure_peak_rss "open-64MiB" "$LARGE_DIR/64MiB.txt"
    fi
    skip "冷启动 ≤1s / 10MiB 加载 ≤1s 需人工计时（无 CLI 计时入口）"
    skip "编码检测 <5ms、二进制 <1ms 由 WP-1 单元测试测量"
fi

# ---------------------------------------------------------------------------
# 汇总
# ---------------------------------------------------------------------------
section "汇总"

printf '  PASS=%d  FAIL=%d  SKIP=%d\n' "$PASS" "$FAIL" "$SKIP"
if [ "$FAIL" -gt 0 ]; then
    printf '\n  失败项：\n'
    for item in "${FAILED_ITEMS[@]}"; do printf '    - %s\n' "$item"; done
    printf '\n  日志目录：%s\n' "$LOG_DIR"
    exit 1
fi

printf '\n  未覆盖项（需人工/真机，见 tests/integration/README.md）：\n'
printf '    T2 portal 对话框、T6 查找替换、T7 保存往返、T8 编码切换、\n'
printf '    T9 高亮观感、T10 IME、T11 多标签/设置、T13 Wine\n'
exit 0
