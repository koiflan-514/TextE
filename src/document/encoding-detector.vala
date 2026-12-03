/* encoding-detector.vala
 *
 * Copyright (C) 2026 TextE contributors
 *
 * SPDX-License-Identifier: GPL-3.0-or-later
 *
 * This file is part of TextE.
 *
 * TextE is free software: you can redistribute it and/or modify
 * it under the terms of the GNU General Public License as published by
 * the Free Software Foundation, either version 3 of the License, or
 * (at your option) any later version.
 *
 * TextE is distributed in the hope that it will be useful,
 * but WITHOUT ANY WARRANTY; without even the implied warranty of
 * MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
 * GNU General Public License for more details.
 *
 * You should have received a copy of the GNU General Public License
 * along with TextE.  If not, see <https://www.gnu.org/licenses/>.
 */

namespace TextE {
  /** 编码检测置信度。 */
  public enum Confidence {
    HIGH, MEDIUM, LOW, NONE
  }

  /** 编码检测结果。 */
  public struct Detection {
    /** iconv 编码名；null 表示无法判定。 */
    public string? charset;
    /** 是否带 BOM。 */
    public bool has_bom;
    /** 检测置信度。 */
    public Confidence confidence;
  }

  /** 编码自动识别与转换（SPEC FR-3）。
   *  四步流水线：BOM 直判 → 严格 UTF-8 校验 → uchardet(64 KiB) → 候选逐个尝试。
   *  uchardet 为可选依赖，由编译宏 UCHARDI 控制；关闭时走候选回退。 */
  public class EncodingDetector : GLib.Object {
    private bool use_uchardet;

    /** @param use_uchardet 是否启用 uchardet 统计检测。 */
    public EncodingDetector (bool use_uchardet) {
      this.use_uchardet = use_uchardet;
    }

    /* uchardet 函数声明：仅在 UCHARDI 启用时编译。
     * 系统无 uchardet.h，C 原型由 Vala 依据下列签名自动生成。 */
#if UCHARDI
    /* 说明：Vala 的 [CCode] 只认 cname/cheader_filename 等参数，`ccode` 会被忽略；
     * C 原型由 Vala 依据下列签名自动生成（array_length_type=gsize 对应 size_t）。 */
    [CCode (cname = "uchardet_new")]
    private static extern void* uchardet_new ();

    [CCode (cname = "uchardet_delete")]
    private static extern void uchardet_delete (void* det);

    [CCode (cname = "uchardet_handle_data")]
    private static extern size_t uchardet_handle_data (void* det,
        [CCode (array_length_type = "gsize")] uint8[] data);

    [CCode (cname = "uchardet_data_end")]
    private static extern size_t uchardet_data_end (void* det);

    [CCode (cname = "uchardet_get_charset")]
    private static extern unowned string? uchardet_get_charset (void* det);
#endif

    /** 四步编码检测流水线。
     *  @param head 采样字节（通常 64 KiB）。
     *  @param bom_name 输出：命中的 BOM 对应编码名（无 BOM 为 null）。
     *  @return 检测结果；charset 为 null 且 confidence 为 NONE 表示无法判定。 */
    public Detection detect (uint8[] head, out string? bom_name) {
      var result = Detection ();
      bom_name = null;
      result.has_bom = false;
      result.confidence = Confidence.NONE;
      result.charset = null;

      // 第 1 步：BOM 直判
      var bom = detect_bom (head);
      if (bom != null) {
        bom_name = bom;
        result.charset = bom;
        result.has_bom = true;
        result.confidence = Confidence.HIGH;
        return result;
      }

      // 第 2 步：严格 UTF-8 校验（空内容视为合法 UTF-8）
      if (head.length == 0) {
        result.charset = "UTF-8";
        result.confidence = Confidence.HIGH;
        return result;
      }
      unowned string head_str = (string) head;
      if (head_str.validate ((ssize_t) head.length)) {
        result.charset = "UTF-8";
        result.confidence = Confidence.HIGH;
        return result;
      }

      // 第 3 步：uchardet 统计检测（可选）
#if UCHARDI
      if (use_uchardet) {
        var cs = normalize_charset (uchardet_detect (head));
        if (cs != null && cs != "" && cs != "ASCII") {
          // uchardet 结果需验证：失败率 < 2% 才可信
          var rate = failure_rate (head, cs);
          if (rate < 0.02) {
            result.charset = cs;
            result.confidence = Confidence.MEDIUM;
            return result;
          }
        }
      }
#endif

      // 第 4 步：候选编码逐个尝试，取失败最少者
      var best = try_candidates_best (head);
      if (best != null) {
        result.charset = best;
        var rate = failure_rate (head, best);
        result.confidence = rate == 0.0 ? Confidence.MEDIUM : Confidence.LOW;
        return result;
      }

      // 兜底：均不可靠
      result.charset = null;
      result.confidence = Confidence.NONE;
      return result;
    }

    /** 将字节数据按指定编码解码为 UTF-8 文本。
     *  @param data 原始字节。
     *  @param encoding iconv 编码名。
     *  @param has_bom 是否剥离前导 BOM。
     *  @param text 输出：解码后的 UTF-8 文本（失败时为空串）。
     *  @return 成功返回 true。 */
    public bool decode (uint8[] data, string encoding, bool has_bom, out string text) {
      text = "";
      // "UTF-8-BOM" 是候选表中的展示用伪编码名，实际交给 iconv 时映射为 UTF-8
      if (encoding == "UTF-8-BOM") {
        encoding = "UTF-8";
        has_bom = true;
      }
      var offset = 0;
      if (has_bom) {
        var bl = bom_length (encoding);
        if (bl > 0 && data.length >= bl && matches_bom (data, encoding, bl)) {
          offset = bl;
        }
      }
      var len = data.length - offset;
      if (len <= 0) {
        text = "";
        return true;
      }
      // 剥离 BOM 后取子数组（GLib.convert 从串首开始，需显式偏移）
      var slice = new uint8[len];
      for (var i = 0; i < len; i++) {
        slice[i] = data[offset + i];
      }
      size_t nread = 0;
      size_t nwritten = 0;
      unowned string src = (string) slice;
      try {
        var decoded = GLib.convert (src, (ssize_t) len, "UTF-8", encoding, out nread, out nwritten);
        text = decoded;
        return true;
      } catch (GLib.Error e) {
        return false;
      }
    }

    /** 将 UTF-8 文本按指定编码编码为字节。
     *  @param utf8_text UTF-8 文本。
     *  @param encoding iconv 编码名。
     *  @param bom 是否在头部写入 BOM（仅 UTF-8/16/32 有 BOM）。
     *  @param bytes 输出：编码后的字节（失败时为空数组）。
     *  @return 成功返回 true。 */
    public bool encode (string utf8_text, string encoding, bool bom, out uint8[] bytes) {
      bytes = new uint8[0];
      // "UTF-8-BOM" 是候选表中的展示用伪编码名，实际交给 iconv 时映射为 UTF-8
      if (encoding == "UTF-8-BOM") {
        encoding = "UTF-8";
        bom = true;
      }
      size_t nread = 0;
      size_t nwritten = 0;
      try {
        var encoded = GLib.convert (utf8_text, (ssize_t) utf8_text.length, encoding, "UTF-8", out nread, out nwritten);
        // 注意：不能使用 encoded.length（Vala 对 string 取 strlen），
        // UTF-16/32 结果含 0x00，会在首个 NUL 处被截断；必须用 nwritten。
        var result = new uint8[(int) nwritten];
        unowned uint8* src = (uint8*) encoded;
        for (var i = 0; i < (int) nwritten; i++) {
          result[i] = src[i];
        }
        if (bom) {
          var bb = bom_bytes (encoding);
          if (bb != null) {
            var merged = new uint8[bb.length + result.length];
            for (var i = 0; i < bb.length; i++) {
              merged[i] = bb[i];
            }
            for (var i = 0; i < result.length; i++) {
              merged[bb.length + i] = result[i];
            }
            result = merged;
          }
        }
        bytes = result;
        return true;
      } catch (GLib.Error e) {
        return false;
      }
    }

    /** 对采样头逐个尝试候选编码，返回可完整转换与可部分转换的编码列表。
     *  @param head 采样字节。
     *  @param partial 输出：可部分转换（失败率 0~2%）的编码。
     *  @return 可完整转换（失败率 0%）的编码，按候选顺序。 */
    public string[] try_candidates (uint8[] head, out string[] partial) {
      string[] fully = {};
      string[] part = {};
      foreach (var enc in EncodingTable.candidate_order ()) {
        var rate = failure_rate (head, enc);
        if (rate == 0.0) {
          fully += enc;
        } else if (rate < 0.02) {
          part += enc;
        }
      }
      partial = part;
      return fully;
    }

    /* ---- 私有辅助 ---- */

    /** 归一化 uchardet 的微软别名：UHC/CP949 实为 EUC-KR 的兼容扩展，
     *  统一显示/记录为 EUC-KR（iconv 解码两者等价，不改解码路径）。 */
    private static string? normalize_charset (string? cs) {
      if (cs == null) {
        return null;
      }
      var upper = cs.up ();
      if (upper == "UHC" || upper == "CP949" || upper == "EUC-KR") {
        return "EUC-KR";
      }
      return cs;
    }

    /** 返回候选中失败率最低且 < 2% 的编码；均不可靠返回 null。
     *  平手时取候选顺序靠前者（UTF-8 在首位，实现平手优先）。 */
    private string? try_candidates_best (uint8[] head) {
      string? best_enc = null;
      double best_rate = 1.0;
      foreach (var enc in EncodingTable.candidate_order ()) {
        var rate = failure_rate (head, enc);
        if (rate < best_rate) {
          best_rate = rate;
          best_enc = enc;
        }
      }
      if (best_rate >= 0.02) {
        return null;
      }
      return best_enc;
    }

    /** 计算以 encoding 解码 head 的失败率（非法字节占比）。
     *  使用 g_convert_with_fallback 以 U+FFFD 替换非法序列，统计替换数。 */
    private double failure_rate (uint8[] head, string encoding) {
      if (head.length == 0) {
        return 0.0;
      }
      size_t nread = 0;
      size_t nwritten = 0;
      unowned string src = (string) head;
      try {
        var out = GLib.convert_with_fallback (src, (ssize_t) head.length,
                                               "UTF-8", encoding, "\uFFFD", out nread, out nwritten);
        var parts = out.split ("\uFFFD");
        var fffd_count = parts.length - 1;
        return (double) fffd_count / (double) head.length;
      } catch (GLib.Error e) {
        // 编码不支持或转换失败 → 视为全失败
        return 1.0;
      }
    }

#if UCHARDI
    /** 调用 uchardet 对采样头做统计检测，返回 iconv 编码名。 */
    private string? uchardet_detect (uint8[] head) {
      var det = uchardet_new ();
      if (det == null) {
        return null;
      }
      uchardet_handle_data (det, head);
      uchardet_data_end (det);
      // uchardet_get_charset 返回库内部指针（unowned），必须先复制再释放句柄
      unowned string? raw = uchardet_get_charset (det);
      string? cs = null;
      if (raw != null) {
        cs = raw;
      }
      uchardet_delete (det);
      return cs;
    }
#endif

    /** 检测采样头 BOM，返回对应编码名（无 BOM 返回 null）。
     *  注意 UTF-32LE(FF FE 00 00) 与 UTF-16LE(FF FE) 前缀重叠，须先判 4 字节。 */
    private static string? detect_bom (uint8[] head) {
      // UTF-8 BOM 需先单独判（3 字节文件也应命中）
      if (head.length >= 3 && head[0] == 0xEF && head[1] == 0xBB && head[2] == 0xBF) {
        return "UTF-8";
      }
      if (head.length >= 4) {
        if (head[0] == 0xFF && head[1] == 0xFE && head[2] == 0x00 && head[3] == 0x00) {
          return "UTF-32LE";
        }
        if (head[0] == 0x00 && head[1] == 0x00 && head[2] == 0xFE && head[3] == 0xFF) {
          return "UTF-32BE";
        }
      }
      if (head.length >= 2) {
        if (head[0] == 0xFF && head[1] == 0xFE) {
          return "UTF-16LE";
        }
        if (head[0] == 0xFE && head[1] == 0xFF) {
          return "UTF-16BE";
        }
      }
      return null;
    }

    /** 返回指定编码的 BOM 字节长度（无 BOM 返回 0）。 */
    private static int bom_length (string encoding) {
      if (encoding == "UTF-8") {
        return 3;
      }
      if (encoding == "UTF-16LE" || encoding == "UTF-16BE") {
        return 2;
      }
      if (encoding == "UTF-32LE" || encoding == "UTF-32BE") {
        return 4;
      }
      return 0;
    }

    /** 校验 data 前 bl 字节是否为 encoding 的合法 BOM。 */
    private static bool matches_bom (uint8[] data, string encoding, int bl) {
      if (encoding == "UTF-8") {
        return data.length >= 3 && data[0] == 0xEF && data[1] == 0xBB && data[2] == 0xBF;
      }
      if (encoding == "UTF-16LE") {
        return data.length >= 2 && data[0] == 0xFF && data[1] == 0xFE;
      }
      if (encoding == "UTF-16BE") {
        return data.length >= 2 && data[0] == 0xFE && data[1] == 0xFF;
      }
      if (encoding == "UTF-32LE") {
        return data.length >= 4 && data[0] == 0xFF && data[1] == 0xFE
          && data[2] == 0x00 && data[3] == 0x00;
      }
      if (encoding == "UTF-32BE") {
        return data.length >= 4 && data[0] == 0x00 && data[1] == 0x00
          && data[2] == 0xFE && data[3] == 0xFF;
      }
      return false;
    }

    /** 返回指定编码的 BOM 字节（无 BOM 返回 null）。 */
    private static uint8[]? bom_bytes (string encoding) {
      if (encoding == "UTF-8") {
        uint8[] b = { 0xEF, 0xBB, 0xBF };
        return b;
      }
      if (encoding == "UTF-16LE") {
        uint8[] b = { 0xFF, 0xFE };
        return b;
      }
      if (encoding == "UTF-16BE") {
        uint8[] b = { 0xFE, 0xFF };
        return b;
      }
      if (encoding == "UTF-32LE") {
        uint8[] b = { 0xFF, 0xFE, 0x00, 0x00 };
        return b;
      }
      if (encoding == "UTF-32BE") {
        uint8[] b = { 0x00, 0x00, 0xFE, 0xFF };
        return b;
      }
      return null;
    }
  }
}
