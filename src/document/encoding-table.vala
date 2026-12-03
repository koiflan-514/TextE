/* encoding-table.vala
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
  /** 编码候选表与显示名映射。
   *  candidate_order 用于“候选逐个尝试”的解码统计，UTF-8 在首位以实现
   *  平手优先；GB18030 不得作为首候选（它是 GBK 超集，会掩盖更精确的 GBK）。 */
  public class EncodingTable : GLib.Object {
    private static string[]? _candidate_order = null;
    private static string[]? _common_encodings = null;

    /** 候选解码顺序：UTF-8 优先，随后 CJK/8-bit，末尾 UTF-16 兜底。 */
    public static unowned string[] candidate_order () {
      if (_candidate_order == null) {
        _candidate_order = {
          "UTF-8", "GB18030", "GBK", "BIG5", "SHIFT_JIS",
          "EUC-JP", "EUC-KR", "WINDOWS-1252", "ISO-8859-15",
          "ISO-8859-1", "UTF-16LE", "UTF-16BE"
        };
      }
      return (!) _candidate_order;
    }

    /** 常用编码（供编码选择对话框列出）。 */
    public static unowned string[] common_encodings () {
      if (_common_encodings == null) {
        _common_encodings = {
          "UTF-8", "UTF-8-BOM", "UTF-16LE", "UTF-16BE", "UTF-32LE", "UTF-32BE",
          "GB18030", "GBK", "BIG5", "SHIFT_JIS", "EUC-KR",
          "WINDOWS-1252", "ISO-8859-1", "ASCII"
        };
      }
      return (!) _common_encodings;
    }

    /** 将 iconv 编码名映射为友好显示名。未知编码原样返回。 */
    public static string display_name (string iconv_name) {
      if (iconv_name == "UTF-8") {
        return "UTF-8";
      }
      if (iconv_name == "UTF-8-BOM") {
        return "UTF-8 (BOM)";
      }
      if (iconv_name == "GB18030") {
        return "GB18030";
      }
      if (iconv_name == "GBK") {
        return "GBK";
      }
      if (iconv_name == "BIG5") {
        return "Big5";
      }
      if (iconv_name == "SHIFT_JIS") {
        return "Shift-JIS";
      }
      if (iconv_name == "EUC-JP") {
        return "EUC-JP";
      }
      if (iconv_name == "EUC-KR") {
        return "EUC-KR";
      }
      // uchardet 可能返回微软别名 UHC/CP949，按 EUC-KR 显示
      if (iconv_name == "UHC" || iconv_name == "CP949") {
        return "EUC-KR";
      }
      if (iconv_name == "WINDOWS-1252") {
        return "Latin-1 (Windows-1252)";
      }
      if (iconv_name == "ISO-8859-15") {
        return "Latin-9 (ISO-8859-15)";
      }
      if (iconv_name == "ISO-8859-1") {
        return "Latin-1 (ISO-8859-1)";
      }
      if (iconv_name == "UTF-16LE") {
        return "UTF-16LE";
      }
      if (iconv_name == "UTF-16BE") {
        return "UTF-16BE";
      }
      if (iconv_name == "UTF-32LE") {
        return "UTF-32LE";
      }
      if (iconv_name == "UTF-32BE") {
        return "UTF-32BE";
      }
      if (iconv_name == "ASCII") {
        return "ASCII";
      }
      return iconv_name;
    }
  }
}
