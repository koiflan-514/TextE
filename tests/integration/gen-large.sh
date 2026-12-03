#!/usr/bin/env bash
# tests/integration/gen-large.sh —— 生成大文件测试样例
# Copyright (C) 2026 TextE contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# 用途：为 T5（大文件策略）/ T12（性能）生成可重复的样例文件。
# 大文件不入库（CONVENTIONS §6.3），一律生成到 /tmp 下的临时目录。
#
# 用法：
#   ./tests/integration/gen-large.sh              # 生成全部样例（约 160 MiB）
#   ./tests/integration/gen-large.sh --quiet      # 静默（只输出错误）
#   ./tests/integration/gen-large.sh --only 8     # 只生成 8MiB 样例
#   OUT_DIR=/data/tmp/texte-large ./tests/integration/gen-large.sh
#
# 生成清单：
#   8MiB.txt       8 MiB 纯文本         → 确认后加载（≤ SOFT_MAX）
#   16MiB.txt      16 MiB 纯文本        → 确认后加载（区间内）
#   64MiB.txt      64 MiB 纯文本        → 边界：等于 HARD_MAX，确认后加载
#   65MiB.txt      65 MiB 纯文本        → 立即拒绝（> HARD_MAX）
#   longline.txt   单行 200000 字符     → 超长行，确认后加载并关闭高亮
#   manylines.txt  760000 行（约 6 MiB）  → 超多行，确认后加载并关闭高亮
#
# 说明：全部为可预测的 ASCII 内容，便于人工核对行数/内容是否完整（不截断）。

set -euo pipefail

OUT_DIR=${OUT_DIR:-/tmp/opencode/texte-large}
QUIET=0
ONLY=""

while [ $# -gt 0 ]; do
    case "$1" in
        --quiet) QUIET=1 ;;
        --only)  ONLY=${2:-}; shift ;;
        -h|--help)
            sed -n '2,26p' "${BASH_SOURCE[0]}" | sed 's/^# \{0,1\}//'
            exit 0
            ;;
        *)
            echo "未知参数：$1（--help 查看用法）" >&2
            exit 2
            ;;
    esac
    shift
done

say() { [ "$QUIET" -eq 1 ] || printf '%s\n' "$1"; }
err() { printf '错误：%s\n' "$1" >&2; }

# 可用磁盘空间检查（单位 KiB）；预留 16 MiB 余量
need_kib=$(( (8 + 16 + 64 + 65 + 1 + 8) * 1024 + 16 * 1024 ))
mkdir -p "$OUT_DIR"
avail_kib=$(df -Pk "$OUT_DIR" | awk 'NR==2 {print $4}')
if [ -n "${avail_kib:-}" ] && [ "$avail_kib" -lt "$need_kib" ]; then
    err "磁盘空间不足：$OUT_DIR 可用 ${avail_kib} KiB，需要约 ${need_kib} KiB"
    exit 1
fi

# 生成 n 行短行文本（每行 8 字节），便于用 wc -l 校验完整性。
# 刻意保持总大小 < 8 MiB，从而单独触发“行数 > MAX_LINE_COUNT”这一条降级判据，
# 不与“文件体积 > SOFT_MAX”混淆。
gen_lines() {
    local out=$1 lines=$2
    awk -v n="$lines" 'BEGIN {
        for (i = 1; i <= n; i++)
            printf "L%06d\n", i
    }' >"$out"
}

# 按字节数生成固定宽度 ASCII 行（每行 80 字节，含换行）
# 先写 bytes-1 字节再补一个换行，保证文件大小精确等于 bytes 且以换行结尾
# （64MiB 样例必须精确落在 HARD_MAX 边界上，多 1 字节会变成“立即拒绝”）。
gen_bytes() {
    local out=$1 bytes=$2
    local line
    line=$(printf '%-79s\n' "TextE large-file sample - predictable ASCII content for integrity check")
    yes "$line" | head -c $((bytes - 1)) >"$out" || true
    printf '\n' >>"$out"
}

want() {
    [ -z "$ONLY" ] && return 0
    case "$ONLY" in
        8)    [ "$1" = "8MiB" ] ;;
        16)   [ "$1" = "16MiB" ] ;;
        64)   [ "$1" = "64MiB" ] ;;
        65)   [ "$1" = "65MiB" ] ;;
        long) [ "$1" = "longline" ] ;;
        many) [ "$1" = "manylines" ] ;;
        *)    return 0 ;;
    esac
}

report() {
    local f=$1
    local size lines
    size=$(stat -c %s "$f")
    lines=$(wc -l <"$f")
    say "$(printf '  %-16s %12d 字节  %9d 行  %s' "$(basename "$f")" "$size" "$lines" "$f")"
}

say "生成目录：$OUT_DIR"

if want 8MiB; then
    say "生成 8MiB.txt（确认后加载的下界）…"
    gen_bytes "$OUT_DIR/8MiB.txt" $((8 * 1024 * 1024))
    report "$OUT_DIR/8MiB.txt"
fi

if want 16MiB; then
    say "生成 16MiB.txt（确认后加载区间中段）…"
    gen_bytes "$OUT_DIR/16MiB.txt" $((16 * 1024 * 1024))
    report "$OUT_DIR/16MiB.txt"
fi

if want 64MiB; then
    say "生成 64MiB.txt（HARD_MAX 边界，应确认后加载）…"
    gen_bytes "$OUT_DIR/64MiB.txt" $((64 * 1024 * 1024))
    report "$OUT_DIR/64MiB.txt"
fi

if want 65MiB; then
    say "生成 65MiB.txt（超过 HARD_MAX，应立即拒绝）…"
    gen_bytes "$OUT_DIR/65MiB.txt" $((65 * 1024 * 1024))
    report "$OUT_DIR/65MiB.txt"
fi

if want longline; then
    say "生成 longline.txt（单行 200000 字符，> MAX_LINE_LENGTH=65536）…"
    # 单行超长：不使用换行，末尾补一个换行避免“无终止行”
    awk 'BEGIN {
        for (i = 0; i < 200000; i++) printf "%c", 65 + (i % 26)
        printf "\n"
    }' >"$OUT_DIR/longline.txt"
    report "$OUT_DIR/longline.txt"
fi

if want manylines; then
    say "生成 manylines.txt（760000 行，> MAX_LINE_COUNT=750000）…"
    gen_lines "$OUT_DIR/manylines.txt" 760000
    report "$OUT_DIR/manylines.txt"
fi

say ""
say "完成。用 GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte $OUT_DIR/8MiB.txt 手工验证。"
