/* test-binary.vala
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

  private static string bin_path (string filename) {
    return "%s/binary/%s".printf (data_root (), filename);
  }

  private static uint8[] load_bin (string filename) {
    var file = GLib.File.new_for_path (bin_path (filename));
    uint8[] data = null;
    string? etag = null;
    file.load_contents (null, out data, out etag);
    return data;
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

  /* ---- BinaryDetector: 二进制样例 ---- */

  private static void test_elf_is_binary () {
    var detector = new BinaryDetector ();
    var data = load_bin ("elf-head.bin");
    GLib.assert_true (detector.looks_binary (data, null));
  }

  private static void test_png_is_binary () {
    var detector = new BinaryDetector ();
    var data = load_bin ("png-head.bin");
    GLib.assert_true (detector.looks_binary (data, null));
  }

  private static void test_zip_is_binary () {
    var detector = new BinaryDetector ();
    var data = load_bin ("zip-head.bin");
    GLib.assert_true (detector.looks_binary (data, null));
  }

  private static void test_random_is_binary () {
    var detector = new BinaryDetector ();
    var data = load_bin ("random.bin");
    GLib.assert_true (detector.looks_binary (data, null));
  }

  private static void test_text_with_nul_is_binary () {
    var detector = new BinaryDetector ();
    var data = load_bin ("text-with-nul.bin");
    GLib.assert_true (detector.looks_binary (data, null));
  }

  /* ---- BinaryDetector: 文本不误杀 ---- */

  private static void test_utf8_text_not_binary () {
    var detector = new BinaryDetector ();
    var data = load_enc ("utf8.txt");
    GLib.assert_false (detector.looks_binary (data, null));
  }

  private static void test_utf8_bom_text_not_binary () {
    var detector = new BinaryDetector ();
    var data = load_enc ("utf8-bom.txt");
    GLib.assert_false (detector.looks_binary (data, null));
  }

  private static void test_utf16le_bom_text_not_binary () {
    var detector = new BinaryDetector ();
    var data = load_enc ("utf16le-bom.txt");
    GLib.assert_false (detector.looks_binary (data, null));
  }

  private static void test_utf16be_bom_text_not_binary () {
    var detector = new BinaryDetector ();
    var data = load_enc ("utf16be-bom.txt");
    GLib.assert_false (detector.looks_binary (data, null));
  }

  private static void test_utf32le_bom_text_not_binary () {
    var detector = new BinaryDetector ();
    var data = load_enc ("utf32le-bom.txt");
    GLib.assert_false (detector.looks_binary (data, null));
  }

  private static void test_gbk_text_not_binary () {
    var detector = new BinaryDetector ();
    var data = load_enc ("gbk.txt");
    GLib.assert_false (detector.looks_binary (data, null));
  }

  /* ---- BinaryDetector: MIME 否决 ---- */

  private static void test_mime_veto () {
    var detector = new BinaryDetector ();
    // 文本内容但 MIME 声明为 image → 否决
    var text_data = load_enc ("utf8.txt");
    GLib.assert_true (detector.looks_binary (text_data, "image/png"));
    GLib.assert_true (detector.looks_binary (text_data, "application/x-executable"));
    GLib.assert_true (detector.looks_binary (text_data, "application/zip"));
    GLib.assert_true (detector.looks_binary (text_data, "application/pdf"));
    // 文本 MIME 不否决
    GLib.assert_false (detector.looks_binary (text_data, "text/plain"));
  }

  /* ---- BinaryDetector: D1 文本 MIME 不得误杀 ---- */

  private static void test_mime_text_types_not_binary () {
    var detector = new BinaryDetector ();
    var text_data = load_enc ("utf8.txt");
    // .json/.py/.js/.sh 等常见文本类型（本机 GIO 会把它们误判为
    // application/x-executable 子类，MIME 判定必须显式放行）
    string[] text_types = {
      "text/plain", "text/html", "text/css", "text/csv",
      "text/javascript", "text/x-python", "text/x-shellscript",
      "application/json", "application/javascript", "application/ecmascript",
      "application/xml", "application/xhtml+xml",
      "application/x-yaml", "application/yaml", "application/toml",
      "application/x-perl", "application/x-ruby"
    };
    foreach (var t in text_types) {
      GLib.assert_false (detector.looks_binary (text_data, t));
    }
    // 真二进制仍须否决
    GLib.assert_true (detector.looks_binary (text_data, "application/x-sharedlib"));
    GLib.assert_true (detector.looks_binary (text_data, "application/gzip"));
    GLib.assert_true (detector.looks_binary (text_data, "application/x-tar"));
  }

  /* ---- BinaryDetector: has_utf16_32_bom ---- */

  private static void test_has_utf16_32_bom () {
    // UTF-16LE BOM: FF FE
    uint8[] u16le = { 0xFF, 0xFE, 0x48, 0x00 };
    GLib.assert_true (BinaryDetector.has_utf16_32_bom (u16le));

    // UTF-16BE BOM: FE FF
    uint8[] u16be = { 0xFE, 0xFF, 0x00, 0x48 };
    GLib.assert_true (BinaryDetector.has_utf16_32_bom (u16be));

    // UTF-32LE BOM: FF FE 00 00
    uint8[] u32le = { 0xFF, 0xFE, 0x00, 0x00, 0x48, 0x00, 0x00, 0x00 };
    GLib.assert_true (BinaryDetector.has_utf16_32_bom (u32le));

    // UTF-32BE BOM: 00 00 FE FF
    uint8[] u32be = { 0x00, 0x00, 0xFE, 0xFF, 0x00, 0x00, 0x00, 0x48 };
    GLib.assert_true (BinaryDetector.has_utf16_32_bom (u32be));

    // 无 BOM
    uint8[] no_bom = { 0x48, 0x65, 0x6C, 0x6C, 0x6F };
    GLib.assert_false (BinaryDetector.has_utf16_32_bom (no_bom));

    // UTF-8 BOM 不算 utf16_32
    uint8[] utf8bom = { 0xEF, 0xBB, 0xBF, 0x48 };
    GLib.assert_false (BinaryDetector.has_utf16_32_bom (utf8bom));

    // 短数据
    uint8[] short_data = { 0xFF };
    GLib.assert_false (BinaryDetector.has_utf16_32_bom (short_data));
  }

  /* ---- BinaryDetector: 控制字符占比 ---- */

  private static void test_control_char_ratio () {
    var detector = new BinaryDetector ();
    // 大量控制字符 → 二进制
    uint8[] controls = new uint8[100];
    for (var i = 0; i < controls.length; i++) {
      controls[i] = 0x01;
    }
    GLib.assert_true (detector.looks_binary (controls, null));

    // 少量控制字符 + 正常文本 → 非二进制
    uint8[] mixed = new uint8[100];
    for (var i = 0; i < mixed.length; i++) {
      mixed[i] = (uint8) ('a' + (i % 26));
    }
    mixed[5] = 0x01;
    mixed[50] = 0x02;
    GLib.assert_false (detector.looks_binary (mixed, null));
  }

  /* ---- main ---- */

  public static int main (string[] args) {
    GLib.Test.init (ref args);
    GLib.Test.add_func ("/test_elf_is_binary", test_elf_is_binary);
    GLib.Test.add_func ("/test_png_is_binary", test_png_is_binary);
    GLib.Test.add_func ("/test_zip_is_binary", test_zip_is_binary);
    GLib.Test.add_func ("/test_random_is_binary", test_random_is_binary);
    GLib.Test.add_func ("/test_text_with_nul_is_binary", test_text_with_nul_is_binary);
    GLib.Test.add_func ("/test_utf8_text_not_binary", test_utf8_text_not_binary);
    GLib.Test.add_func ("/test_utf8_bom_text_not_binary", test_utf8_bom_text_not_binary);
    GLib.Test.add_func ("/test_utf16le_bom_text_not_binary", test_utf16le_bom_text_not_binary);
    GLib.Test.add_func ("/test_utf16be_bom_text_not_binary", test_utf16be_bom_text_not_binary);
    GLib.Test.add_func ("/test_utf32le_bom_text_not_binary", test_utf32le_bom_text_not_binary);
    GLib.Test.add_func ("/test_gbk_text_not_binary", test_gbk_text_not_binary);
    GLib.Test.add_func ("/test_mime_veto", test_mime_veto);
    GLib.Test.add_func ("/test_mime_text_types_not_binary", test_mime_text_types_not_binary);
    GLib.Test.add_func ("/test_has_utf16_32_bom", test_has_utf16_32_bom);
    GLib.Test.add_func ("/test_control_char_ratio", test_control_char_ratio);
    return GLib.Test.run ();
  }
}
