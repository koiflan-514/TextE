/* binary-detector.vala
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
  /** 二进制文件三级判定（SPEC FR-5）。
   *  第 0 级 MIME 弱否决 → 第 1 级 NUL+多字节修正 → 第 2 级控制字符占比。
   *  UTF-16/32 带 BOM 的文本在最前被排除，绝不误杀。
   *  算法思路 inspired by zlib txtvsbin 与 GtkSourceView is_utf8_sample
   *  （见 docs/research/oss-editors.md §6.1）。 */
  public class BinaryDetector : GLib.Object {
    [CCode (cname = "g_content_type_is_a")]
    private static extern bool g_content_type_is_a (string type, string possible_type);

    public BinaryDetector () {
    }

    /** 判定采样头是否疑似二进制。
     *  @param head 采样字节（通常 8 KiB）。
     *  @param content_type 由 GFile 查询到的 MIME 类型，可为 null（跳过 MIME 否决）。
     *  @return true 表示命中二进制，应拒绝打开。 */
    public bool looks_binary (uint8[] head, string? content_type) {
      // BOM 优先排除：UTF-16/32 带 BOM 的文本一定是文本，先于 MIME 否决
      if (has_utf16_32_bom (head)) {
        return false;
      }

      // 第 0 级：MIME 弱否决（只能否决，不能作为“通过”依据）
      if (content_type != null && is_binary_mime (content_type)) {
        return true;
      }

      // 第 1 级：NUL + 多字节修正
      var has_nul = false;
      var has_multibyte = false;
      for (var i = 0; i < head.length; i++) {
        if (head[i] == 0x00) {
          has_nul = true;
        } else if (has_valid_multibyte_at (head, i)) {
          // 存在合法多字节 UTF-8 序列 → 可能是 UTF-16/32 交错 NUL
          has_multibyte = true;
        }
      }
      if (has_nul) {
        // 仅当“存在合法多字节 UTF-8 序列”且 NUL 呈 UTF-16/32 交错分布时，
        // 才可解释为无 BOM 的宽字符文本；随机/可执行文件里的偶发多字节不计。
        return !(has_multibyte && looks_like_interleaved_nul (head));
      }

      // 第 2 级：控制字符占比 > 30% → 二进制
      var control_count = 0;
      for (var i = 0; i < head.length; i++) {
        var b = head[i];
        if (b <= 0x08 || (b >= 0x0E && b <= 0x1F) || b == 0x7F) {
          control_count++;
        }
      }
      return head.length > 0 && (double) control_count / (double) head.length > 0.30;
    }

    /** 检查采样头是否以 UTF-16LE/BE 或 UTF-32LE/BE BOM 开头。 */
    public static bool has_utf16_32_bom (uint8[] head) {
      if (head.length >= 4) {
        // UTF-32LE: FF FE 00 00
        if (head[0] == 0xFF && head[1] == 0xFE && head[2] == 0x00 && head[3] == 0x00) {
          return true;
        }
        // UTF-32BE: 00 00 FE FF
        if (head[0] == 0x00 && head[1] == 0x00 && head[2] == 0xFE && head[3] == 0xFF) {
          return true;
        }
      }
      if (head.length >= 2) {
        // UTF-16LE: FF FE
        if (head[0] == 0xFF && head[1] == 0xFE) {
          return true;
        }
        // UTF-16BE: FE FF
        if (head[0] == 0xFE && head[1] == 0xFF) {
          return true;
        }
      }
      return false;
    }

    /** 判断 content_type 是否属于二进制类（MIME 弱否决名单）。
     *  注意：g_content_type_is_a 不支持 "image/*" 这类通配符，
     *  媒体大类必须用前缀匹配；具体应用类型再交给 GIO 判定继承关系。 */
    private static bool is_binary_mime (string content_type) {
      if (content_type.has_prefix ("image/")
          || content_type.has_prefix ("audio/")
          || content_type.has_prefix ("video/")) {
        return true;
      }
      if (g_content_type_is_a (content_type, "application/x-executable")) {
        return true;
      }
      if (g_content_type_is_a (content_type, "application/zip")) {
        return true;
      }
      if (g_content_type_is_a (content_type, "application/gzip")) {
        return true;
      }
      if (g_content_type_is_a (content_type, "application/x-tar")) {
        return true;
      }
      if (g_content_type_is_a (content_type, "application/pdf")) {
        return true;
      }
      return false;
    }

    /** 判断 NUL 是否呈 UTF-16/32 交错分布（无 BOM 宽字符文本的特征）。
     *  UTF-16LE/BE：NUL 几乎全部落在奇/偶下标；
     *  UTF-32LE/BE：NUL 几乎全部落在 mod 4 的 1/2/3 或 0/1/2 位。 */
    private static bool looks_like_interleaved_nul (uint8[] head) {
      if (head.length < 8) {
        return false;
      }
      int nul_count = 0;
      int[] parity = { 0, 0 };
      int[] mod4 = { 0, 0, 0, 0 };
      for (var i = 0; i < head.length; i++) {
        if (head[i] == 0x00) {
          nul_count++;
          parity[i % 2]++;
          mod4[i % 4]++;
        }
      }
      if (nul_count < 4) {
        return false;
      }
      var denom = (double) nul_count;
      var parity_share = (double) (parity[0] > parity[1] ? parity[0] : parity[1]) / denom;
      var u32le_share = (double) (mod4[1] + mod4[2] + mod4[3]) / denom;
      var u32be_share = (double) (mod4[0] + mod4[1] + mod4[2]) / denom;
      return parity_share >= 0.90 || u32le_share >= 0.90 || u32be_share >= 0.90;
    }

    /** 检查 head[i] 是否为一个合法 UTF-8 多字节序列的首字节，
     *  且后续字节构成合法续字节序列。用于 NUL 修正判定。 */
    private static bool has_valid_multibyte_at (uint8[] head, int i) {
      var b = head[i];
      if (b >= 0xC2 && b <= 0xDF) {
        // 2 字节序列：需 1 个续字节
        return i + 1 < head.length && head[i + 1] >= 0x80 && head[i + 1] <= 0xBF;
      }
      if (b >= 0xE0 && b <= 0xEF) {
        // 3 字节序列：需 2 个续字节
        return i + 2 < head.length
          && head[i + 1] >= 0x80 && head[i + 1] <= 0xBF
          && head[i + 2] >= 0x80 && head[i + 2] <= 0xBF;
      }
      if (b >= 0xF0 && b <= 0xF4) {
        // 4 字节序列：需 3 个续字节
        return i + 3 < head.length
          && head[i + 1] >= 0x80 && head[i + 1] <= 0xBF
          && head[i + 2] >= 0x80 && head[i + 2] <= 0xBF
          && head[i + 3] >= 0x80 && head[i + 3] <= 0xBF;
      }
      return false;
    }
  }
}
