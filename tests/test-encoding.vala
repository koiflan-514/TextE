/* test-encoding.vala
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
  /* ---- 测试辅助 ---- */

  /** 数据根目录：meson test 通过 TEXTE_TEST_DATA_DIR 注入；直接运行时回落源码相对路径。 */
  private static string data_root () {
    var env = GLib.Environment.get_variable ("TEXTE_TEST_DATA_DIR");
    if (env != null && env != "") {
      return env;
    }
    return "tests/data";
  }

  private static string enc_path (string filename) {
    return "%s/encoding/%s".printf (data_root (), filename);
  }

  private static uint8[] load_enc (string filename) {
    var file = GLib.File.new_for_path (enc_path (filename));
    uint8[] data = null;
    string? etag = null;
    file.load_contents (null, out data, out etag);
    return data;
  }

  private static int strv_index (string[] arr, string needle) {
    for (var i = 0; i < arr.length; i++) {
      if (arr[i] == needle) {
        return i;
      }
    }
    return -1;
  }

  /* ---- EncodingTable ---- */

  private static void test_candidate_order () {
    var order = EncodingTable.candidate_order ();
    // UTF-8 必须为首候选（平手优先）
    GLib.assert_cmpstr (order[0], GLib.CompareOperator.EQ, "UTF-8");
    // GB18030 不得作为首候选
    var gb18030_idx = -1;
    for (var i = 0; i < order.length; i++) {
      if (order[i] == "GB18030") {
        gb18030_idx = i;
        break;
      }
    }
    GLib.assert_true (gb18030_idx > 0);
    // 应包含关键 CJK 编码
    GLib.assert_true (strv_index (order, "GBK") >= 0);
    GLib.assert_true (strv_index (order, "BIG5") >= 0);
    GLib.assert_true (strv_index (order, "SHIFT_JIS") >= 0);
    GLib.assert_true (strv_index (order, "EUC-KR") >= 0);
  }

  private static void test_common_encodings () {
    var common = EncodingTable.common_encodings ();
    GLib.assert_true (strv_index (common, "UTF-8") >= 0);
    GLib.assert_true (strv_index (common, "GB18030") >= 0);
    GLib.assert_true (strv_index (common, "GBK") >= 0);
    GLib.assert_true (strv_index (common, "BIG5") >= 0);
    GLib.assert_true (strv_index (common, "SHIFT_JIS") >= 0);
    GLib.assert_true (strv_index (common, "EUC-KR") >= 0);
  }

  private static void test_display_name () {
    GLib.assert_cmpstr (EncodingTable.display_name ("UTF-8"), GLib.CompareOperator.EQ, "UTF-8");
    GLib.assert_cmpstr (EncodingTable.display_name ("BIG5"), GLib.CompareOperator.EQ, "Big5");
    GLib.assert_cmpstr (EncodingTable.display_name ("SHIFT_JIS"), GLib.CompareOperator.EQ, "Shift-JIS");
    GLib.assert_cmpstr (EncodingTable.display_name ("WINDOWS-1252"),
                             GLib.CompareOperator.EQ, "Latin-1 (Windows-1252)");
    // D3：uchardet 的微软别名 UHC/CP949 显示为 EUC-KR
    GLib.assert_cmpstr (EncodingTable.display_name ("UHC"),
                             GLib.CompareOperator.EQ, "EUC-KR");
    GLib.assert_cmpstr (EncodingTable.display_name ("CP949"),
                             GLib.CompareOperator.EQ, "EUC-KR");
    // 未知编码原样返回
    GLib.assert_cmpstr (EncodingTable.display_name ("UNKNOWN-ENC"),
                             GLib.CompareOperator.EQ, "UNKNOWN-ENC");
  }

  /* ---- FileLimits ---- */

  private static void test_file_limits_boundaries () {
    var limits = new FileLimits ();
    // need_confirm: SOFT < size <= HARD
    GLib.assert_false (limits.need_confirm (FileLimits.SOFT_MAX_BYTES));
    GLib.assert_true (limits.need_confirm (FileLimits.SOFT_MAX_BYTES + 1));
    GLib.assert_true (limits.need_confirm (FileLimits.HARD_MAX_BYTES));
    GLib.assert_false (limits.need_confirm (FileLimits.HARD_MAX_BYTES + 1));
    // too_large: size > HARD
    GLib.assert_false (limits.too_large (FileLimits.HARD_MAX_BYTES));
    GLib.assert_true (limits.too_large (FileLimits.HARD_MAX_BYTES + 1));
    // 属性可覆盖
    var custom = new FileLimits ();
    custom.soft_max_bytes = 100;
    custom.hard_max_bytes = 200;
    GLib.assert_true (custom.need_confirm (150));
    GLib.assert_true (custom.too_large (201));
  }

  /* ---- EncodingDetector: BOM ---- */

  private static void test_detect_bom () {
    var detector = new EncodingDetector (true);

    // UTF-8 BOM
    var utf8bom = load_enc ("utf8-bom.txt");
    string? bom = null;
    var d = detector.detect (utf8bom, out bom);
    GLib.assert_cmpstr (bom, GLib.CompareOperator.EQ, "UTF-8");
    GLib.assert_true (d.has_bom);
    GLib.assert_cmpstr (d.charset, GLib.CompareOperator.EQ, "UTF-8");
    GLib.assert_true (d.confidence == Confidence.HIGH);

    // UTF-16LE BOM
    var u16le = load_enc ("utf16le-bom.txt");
    bom = null;
    d = detector.detect (u16le, out bom);
    GLib.assert_cmpstr (bom, GLib.CompareOperator.EQ, "UTF-16LE");
    GLib.assert_true (d.has_bom);
    GLib.assert_cmpstr (d.charset, GLib.CompareOperator.EQ, "UTF-16LE");

    // UTF-16BE BOM
    var u16be = load_enc ("utf16be-bom.txt");
    bom = null;
    d = detector.detect (u16be, out bom);
    GLib.assert_cmpstr (bom, GLib.CompareOperator.EQ, "UTF-16BE");

    // UTF-32LE BOM
    var u32le = load_enc ("utf32le-bom.txt");
    bom = null;
    d = detector.detect (u32le, out bom);
    GLib.assert_cmpstr (bom, GLib.CompareOperator.EQ, "UTF-32LE");
  }

  /* ---- EncodingDetector: 严格 UTF-8 ---- */

  private static void test_detect_utf8 () {
    var detector = new EncodingDetector (true);

    // 无 BOM UTF-8
    var utf8 = load_enc ("utf8.txt");
    string? bom = null;
    var d = detector.detect (utf8, out bom);
    GLib.assert_cmpstr (d.charset, GLib.CompareOperator.EQ, "UTF-8");
    GLib.assert_false (d.has_bom);
    GLib.assert_true (d.confidence == Confidence.HIGH);

    // 纯 ASCII
    var ascii = load_enc ("ascii.txt");
    bom = null;
    d = detector.detect (ascii, out bom);
    GLib.assert_cmpstr (d.charset, GLib.CompareOperator.EQ, "UTF-8");
    GLib.assert_false (d.has_bom);
  }

  /* ---- EncodingDetector: CJK 样例 ---- */

  private static void test_detect_cjk () {
    var detector = new EncodingDetector (true);

    // GBK
    var gbk = load_enc ("gbk.txt");
    string? bom = null;
    var d = detector.detect (gbk, out bom);
    GLib.assert_nonnull (d.charset);
    GLib.assert_true (d.charset == "GBK" || d.charset == "GB18030");
    // 解码验证
    var text = "";
    GLib.assert_true (detector.decode (gbk, d.charset, false, out text));
    GLib.assert_true (text.contains ("中文"));

    // Big5
    var big5 = load_enc ("big5.txt");
    bom = null;
    d = detector.detect (big5, out bom);
    GLib.assert_nonnull (d.charset);
    text = "";
    GLib.assert_true (detector.decode (big5, d.charset, false, out text));
    GLib.assert_true (text.contains ("中文"));

    // Shift-JIS
    var sjis = load_enc ("shift-jis.txt");
    bom = null;
    d = detector.detect (sjis, out bom);
    GLib.assert_nonnull (d.charset);
    text = "";
    GLib.assert_true (detector.decode (sjis, d.charset, false, out text));
    GLib.assert_true (text.contains ("日本語"));

    // EUC-KR
    var euckr = load_enc ("euc-kr.txt");
    bom = null;
    d = detector.detect (euckr, out bom);
    GLib.assert_nonnull (d.charset);
    text = "";
    GLib.assert_true (detector.decode (euckr, d.charset, false, out text));
    GLib.assert_true (text.contains ("한국어"));

    // Latin-1
    var latin1 = load_enc ("latin1.txt");
    bom = null;
    d = detector.detect (latin1, out bom);
    GLib.assert_nonnull (d.charset);
    text = "";
    GLib.assert_true (detector.decode (latin1, d.charset, false, out text));
    GLib.assert_true (text.contains ("Café"));
  }

  /* ---- D3：UHC/CP949 归一为 EUC-KR ---- */

  private static void test_uhc_normalized_to_euc_kr () {
#if UCHARDI
    var detector = new EncodingDetector (true);
    var euckr = load_enc ("euc-kr.txt");
    string? bom = null;
    var d = detector.detect (euckr, out bom);
    // 本机 uchardet 原报 UHC；归一后必须是 EUC-KR
    GLib.assert_cmpstr (d.charset, GLib.CompareOperator.EQ, "EUC-KR");
    string text = "";
    GLib.assert_true (detector.decode (euckr, "EUC-KR", false, out text));
    GLib.assert_true (text.contains ("한국어"));
#endif
  }

  /* ---- EncodingDetector: decode/encode 往返 ---- */

  private static void test_roundtrip_utf8 () {
    var detector = new EncodingDetector (true);
    var original = "Hello, 世界！这是测试文本。";
    uint8[] bytes = null;
    GLib.assert_true (detector.encode (original, "UTF-8", false, out bytes));
    string text = "";
    GLib.assert_true (detector.decode (bytes, "UTF-8", false, out text));
    GLib.assert_cmpstr (text, GLib.CompareOperator.EQ, original);
  }

  private static void test_roundtrip_gbk () {
    var detector = new EncodingDetector (true);
    var original = "中文编码测试";
    uint8[] bytes = null;
    GLib.assert_true (detector.encode (original, "GBK", false, out bytes));
    string text = "";
    GLib.assert_true (detector.decode (bytes, "GBK", false, out text));
    GLib.assert_cmpstr (text, GLib.CompareOperator.EQ, original);
  }

  private static void test_decode_utf16le_bom () {
    var detector = new EncodingDetector (true);
    var data = load_enc ("utf16le-bom.txt");
    string text = "";
    GLib.assert_true (detector.decode (data, "UTF-16LE", true, out text));
    GLib.assert_true (text.contains ("中文"));
    GLib.assert_false (text.has_prefix ("\uFEFF"));
  }

  /* ---- EncodingDetector: try_candidates ---- */

  private static void test_try_candidates () {
    var detector = new EncodingDetector (true);
    var gbk = load_enc ("gbk.txt");
    string[] partial = null;
    var fully = detector.try_candidates (gbk, out partial);
    GLib.assert_true (fully.length > 0);
    GLib.assert_true (strv_index (fully, "GBK") >= 0);
    GLib.assert_true (strv_index (fully, "GB18030") >= 0);
  }

  /* ---- main ---- */

  public static int main (string[] args) {
    GLib.Test.init (ref args);
    GLib.Test.add_func ("/test_candidate_order", test_candidate_order);
    GLib.Test.add_func ("/test_common_encodings", test_common_encodings);
    GLib.Test.add_func ("/test_display_name", test_display_name);
    GLib.Test.add_func ("/test_file_limits_boundaries", test_file_limits_boundaries);
    GLib.Test.add_func ("/test_detect_bom", test_detect_bom);
    GLib.Test.add_func ("/test_detect_utf8", test_detect_utf8);
    GLib.Test.add_func ("/test_detect_cjk", test_detect_cjk);
    GLib.Test.add_func ("/test_uhc_normalized_to_euc_kr", test_uhc_normalized_to_euc_kr);
    GLib.Test.add_func ("/test_roundtrip_utf8", test_roundtrip_utf8);
    GLib.Test.add_func ("/test_roundtrip_gbk", test_roundtrip_gbk);
    GLib.Test.add_func ("/test_decode_utf16le_bom", test_decode_utf16le_bom);
    GLib.Test.add_func ("/test_try_candidates", test_try_candidates);
    return GLib.Test.run ();
  }
}
