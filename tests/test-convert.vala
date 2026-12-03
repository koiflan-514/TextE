/* test-convert.vala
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

  private static string bin_path (string filename) {
    return "%s/binary/%s".printf (data_root (), filename);
  }

  private static uint8[] load_file (string path) {
    var file = GLib.File.new_for_path (path);
    uint8[] data = null;
    string? etag = null;
    file.load_contents (null, out data, out etag);
    return data;
  }

  private static string tmp_path (string name) {
    return "/tmp/opencode/wp1-verify/test-%s".printf (name);
  }

  /* ---- 异步运行辅助（协程 + 主循环） ---- */

  private class ProbeHolder {
    public LoadResult result;
  }

  private static LoadResult run_probe (FileLoader loader, GLib.File file, string? forced) {
    var holder = new ProbeHolder ();
    var loop = new GLib.MainLoop (null, false);
    probe_coro (loader, file, forced, holder, loop);
    loop.run ();
    return holder.result;
  }

  private static async void probe_coro (FileLoader loader, GLib.File file,
                                        string? forced, ProbeHolder holder,
                                        GLib.MainLoop loop) {
    holder.result = yield loader.probe_and_read (file, forced, null);
    loop.quit ();
  }

  private class SaveHolder {
    public bool value = false;
    public GLib.Error? error = null;
  }

  private static bool run_save_bytes (FileSaver saver, GLib.File target, uint8[] data) {
    var holder = new SaveHolder ();
    var loop = new GLib.MainLoop (null, false);
    save_bytes_coro (saver, target, data, holder, loop);
    loop.run ();
    return holder.value && holder.error == null;
  }

  private static async void save_bytes_coro (FileSaver saver, GLib.File target,
                                             uint8[] data, SaveHolder holder,
                                             GLib.MainLoop loop) {
    try {
      holder.value = yield saver.save_bytes (target, data, null);
    } catch (GLib.Error e) {
      holder.error = e;
    }
    loop.quit ();
  }

  private static bool run_save_document (FileSaver saver, Document doc, GLib.File? target,
                                          string? enc, bool? bom, string? newline) {
    var holder = new SaveHolder ();
    var loop = new GLib.MainLoop (null, false);
    save_doc_coro (saver, doc, target, enc, bom, newline, holder, loop);
    loop.run ();
    return holder.value && holder.error == null;
  }

  private static async void save_doc_coro (FileSaver saver, Document doc, GLib.File? target,
                                            string? enc, bool? bom, string? newline,
                                            SaveHolder holder, GLib.MainLoop loop) {
    try {
      holder.value = yield saver.save_document (doc, target, enc, bom, newline, null);
    } catch (GLib.Error e) {
      holder.error = e;
    }
    loop.quit ();
  }

  /* ---- decode/encode 往返 ---- */

  private static void test_roundtrip_all_encodings () {
    var detector = new EncodingDetector (true);
    // Vala 0.56 不支持匿名元组数组，改用并行数组
    string[] encs = {
      "UTF-8", "GBK", "GB18030", "BIG5", "SHIFT_JIS", "EUC-KR",
      "WINDOWS-1252", "UTF-16LE", "UTF-16BE"
    };
    string[] texts = {
      "Hello, 世界！测试文本。", "中文编码测试文本", "中文编码测试文本",
      "中文編碼測試文本", "日本語のテスト", "한국어 테스트",
      "Café résumé", "UTF16 测试", "UTF16 测试"
    };
    bool[] boms = { false, false, false, false, false, false, false, true, true };
    for (var i = 0; i < encs.length; i++) {
      var enc = encs[i];
      var text = texts[i];
      var bom = boms[i];
      uint8[] bytes = null;
      GLib.assert_true (detector.encode (text, enc, bom, out bytes));
      string decoded = "";
      GLib.assert_true (detector.decode (bytes, enc, bom, out decoded));
      GLib.assert_cmpstr (decoded, GLib.CompareOperator.EQ, text);
    }
  }

  /* ---- Document ---- */

  private static void test_document_apply_load () {
    var doc = new Document ();
    var result = LoadResult ();
    result.outcome = LoadOutcome.SUCCESS;
    result.encoding = "UTF-8";
    result.has_bom = false;
    result.newline_type = "lf";
    result.text = "测试内容";
    result.file_size = 4;
    doc.apply_load (result);
    GLib.assert_cmpstr (doc.buffer.text, GLib.CompareOperator.EQ, "测试内容");
    GLib.assert_cmpstr (doc.encoding, GLib.CompareOperator.EQ, "UTF-8");
    GLib.assert_false (doc.has_bom);
    GLib.assert_cmpstr (doc.newline_type, GLib.CompareOperator.EQ, "lf");
  }

  private static void test_document_set_encoding () {
    var doc = new Document ();
    var encoding_changed = false;
    doc.encoding_changed.connect (() => { encoding_changed = true; });
    doc.set_encoding ("GBK", true);
    GLib.assert_cmpstr (doc.encoding, GLib.CompareOperator.EQ, "GBK");
    GLib.assert_true (doc.has_bom);
    GLib.assert_true (encoding_changed);
  }

  private static void test_document_set_newline () {
    var doc = new Document ();
    var newline_changed = false;
    doc.newline_changed.connect (() => { newline_changed = true; });
    doc.set_newline_type ("crlf");
    GLib.assert_cmpstr (doc.newline_type, GLib.CompareOperator.EQ, "crlf");
    GLib.assert_true (newline_changed);
  }

  /* ---- FileLoader ---- */

  private static void test_loader_utf8_success () {
    var limits = new FileLimits ();
    var detector = new EncodingDetector (true);
    var bin = new BinaryDetector ();
    var loader = new FileLoader (limits, detector, bin);
    var file = GLib.File.new_for_path (enc_path ("utf8.txt"));
    var result = run_probe (loader, file, null);
    GLib.assert_true (result.outcome == LoadOutcome.SUCCESS);
    GLib.assert_cmpstr (result.encoding, GLib.CompareOperator.EQ, "UTF-8");
    GLib.assert_false (result.has_bom);
    GLib.assert_true (result.text.contains ("中文"));
  }

  private static void test_loader_binary_rejected () {
    var limits = new FileLimits ();
    var detector = new EncodingDetector (true);
    var bin = new BinaryDetector ();
    var loader = new FileLoader (limits, detector, bin);
    var file = GLib.File.new_for_path (bin_path ("elf-head.bin"));
    var result = run_probe (loader, file, null);
    GLib.assert_true (result.outcome == LoadOutcome.BINARY_REJECTED);
  }

  private static void test_loader_file_too_large () {
    // 用极小阈值避免创建大文件
    var limits = new FileLimits ();
    limits.soft_max_bytes = 10;
    limits.hard_max_bytes = 20;
    var detector = new EncodingDetector (true);
    var bin = new BinaryDetector ();
    var loader = new FileLoader (limits, detector, bin);
    // 创建 50 字节文件
    var tmp = GLib.File.new_for_path (tmp_path ("too-large.txt"));
    uint8[] data = new uint8[50];
    for (var i = 0; i < data.length; i++) {
      data[i] = (uint8) ('a' + (i % 26));
    }
    string? etag = null;
    tmp.replace_contents (data, null, false, GLib.FileCreateFlags.NONE,
                          out etag, null);
    var result = run_probe (loader, tmp, null);
    GLib.assert_true (result.outcome == LoadOutcome.FILE_TOO_LARGE);
  }

  private static void test_loader_need_confirm () {
    var limits = new FileLimits ();
    limits.soft_max_bytes = 10;
    limits.hard_max_bytes = 100;
    var detector = new EncodingDetector (true);
    var bin = new BinaryDetector ();
    var loader = new FileLoader (limits, detector, bin);
    // 创建 50 字节 UTF-8 文件
    var tmp = GLib.File.new_for_path (tmp_path ("need-confirm.txt"));
    var text = "这是一个用于测试需要确认的大文件加载的文本内容。";
    uint8[] bytes = null;
    var enc = new EncodingDetector (true);
    enc.encode (text, "UTF-8", false, out bytes);
    string? etag = null;
    tmp.replace_contents (bytes, null, false, GLib.FileCreateFlags.NONE,
                          out etag, null);
    var result = run_probe (loader, tmp, null);
    GLib.assert_true (result.outcome == LoadOutcome.NEED_CONFIRM);
    // read_confirmed 后应成功
    var confirmed = run_read_confirmed (loader, tmp, "UTF-8");
    GLib.assert_true (confirmed.outcome == LoadOutcome.SUCCESS);
    GLib.assert_true (confirmed.text.contains ("文本"));
  }

  /* ---- D2：单行超长（< 8 MiB）必须 NEED_CONFIRM ---- */

  private static void test_loader_overlong_line_need_confirm () {
    var limits = new FileLimits ();
    var detector = new EncodingDetector (true);
    var bin = new BinaryDetector ();
    var loader = new FileLoader (limits, detector, bin);

    // 100,000 字节单行（无换行）→ 应弹确认，而非直接 SUCCESS
    var tmp = GLib.File.new_for_path (tmp_path ("overlong-100k.txt"));
    uint8[] data = new uint8[100000];
    for (var i = 0; i < data.length; i++) {
      data[i] = (uint8) 'a';
    }
    string? etag = null;
    tmp.replace_contents (data, null, false, GLib.FileCreateFlags.NONE,
                          out etag, null);
    var result = run_probe (loader, tmp, null);
    GLib.assert_true (result.outcome == LoadOutcome.NEED_CONFIRM);

    // 边界：恰好 max_line_length(65536) 字节的单行不触发确认
    var edge = GLib.File.new_for_path (tmp_path ("overlong-edge-65536.txt"));
    uint8[] edge_data = new uint8[FileLimits.MAX_LINE_LENGTH];
    for (var i = 0; i < edge_data.length; i++) {
      edge_data[i] = (uint8) 'b';
    }
    edge.replace_contents (edge_data, null, false, GLib.FileCreateFlags.NONE,
                           out etag, null);
    var edge_result = run_probe (loader, edge, null);
    GLib.assert_true (edge_result.outcome == LoadOutcome.SUCCESS);
  }

  private static LoadResult run_read_confirmed (FileLoader loader, GLib.File file, string enc) {    var holder = new ProbeHolder ();
    var loop = new GLib.MainLoop (null, false);
    read_confirmed_coro (loader, file, enc, holder, loop);
    loop.run ();
    return holder.result;
  }

  private static async void read_confirmed_coro (FileLoader loader, GLib.File file,
                                                 string enc, ProbeHolder holder,
                                                 GLib.MainLoop loop) {
    holder.result = yield loader.read_confirmed (file, enc, null);
    loop.quit ();
  }

  private static void test_loader_forced_encoding () {
    var limits = new FileLimits ();
    var detector = new EncodingDetector (true);
    var bin = new BinaryDetector ();
    var loader = new FileLoader (limits, detector, bin);
    var file = GLib.File.new_for_path (enc_path ("gbk.txt"));
    var result = run_probe (loader, file, "GBK");
    GLib.assert_true (result.outcome == LoadOutcome.SUCCESS);
    GLib.assert_cmpstr (result.encoding, GLib.CompareOperator.EQ, "GBK");
    GLib.assert_true (result.text.contains ("中文"));
  }

  /* ---- FileSaver ---- */

  private static void test_saver_save_bytes () {
    var detector = new EncodingDetector (true);
    var saver = new FileSaver (detector);
    var tmp = GLib.File.new_for_path (tmp_path ("save-bytes.bin"));
    uint8[] data = { 0x68, 0x65, 0x6C, 0x6C, 0x6F };
    GLib.assert_true (run_save_bytes (saver, tmp, data));
    // 验证内容
    var saved = load_file (tmp_path ("save-bytes.bin"));
    GLib.assert_cmpmem (saved, data);
  }

  private static void test_saver_save_document_utf8 () {
    var detector = new EncodingDetector (true);
    var saver = new FileSaver (detector);
    var doc = new Document ();
    var result = LoadResult ();
    result.outcome = LoadOutcome.SUCCESS;
    result.encoding = "UTF-8";
    result.has_bom = false;
    result.newline_type = "lf";
    result.text = "保存测试内容";
    doc.apply_load (result);
    var tmp = GLib.File.new_for_path (tmp_path ("save-doc-utf8.txt"));
    GLib.assert_true (run_save_document (saver, doc, tmp, null, null, null));
    var saved = load_file (tmp_path ("save-doc-utf8.txt"));
    uint8[] expected = null;
    detector.encode ("保存测试内容", "UTF-8", false, out expected);
    GLib.assert_cmpmem (saved, expected);
  }

  private static void test_saver_save_document_gbk () {
    var detector = new EncodingDetector (true);
    var saver = new FileSaver (detector);
    var doc = new Document ();
    var result = LoadResult ();
    result.outcome = LoadOutcome.SUCCESS;
    result.encoding = "UTF-8";
    result.has_bom = false;
    result.newline_type = "lf";
    result.text = "中文保存测试";
    doc.apply_load (result);
    var tmp = GLib.File.new_for_path (tmp_path ("save-doc-gbk.txt"));
    // 覆盖编码为 GBK
    GLib.assert_true (run_save_document (saver, doc, tmp, "GBK", false, "lf"));
    var saved = load_file (tmp_path ("save-doc-gbk.txt"));
    uint8[] expected = null;
    detector.encode ("中文保存测试", "GBK", false, out expected);
    GLib.assert_cmpmem (saved, expected);
  }

  private static void test_saver_save_document_crlf () {
    var detector = new EncodingDetector (true);
    var saver = new FileSaver (detector);
    var doc = new Document ();
    var result = LoadResult ();
    result.outcome = LoadOutcome.SUCCESS;
    result.encoding = "UTF-8";
    result.has_bom = false;
    result.newline_type = "lf";
    result.text = "line1\nline2";
    doc.apply_load (result);
    var tmp = GLib.File.new_for_path (tmp_path ("save-doc-crlf.txt"));
    GLib.assert_true (run_save_document (saver, doc, tmp, null, null, "crlf"));
    var saved = load_file (tmp_path ("save-doc-crlf.txt"));
    uint8[] expected = null;
    detector.encode ("line1\r\nline2", "UTF-8", false, out expected);
    GLib.assert_cmpmem (saved, expected);
  }

  private static void test_saver_save_document_null_target () {
    var detector = new EncodingDetector (true);
    var saver = new FileSaver (detector);
    var doc = new Document ();
    GLib.assert_false (run_save_document (saver, doc, null, null, null, null));
  }

  /* ---- main ---- */

  public static int main (string[] args) {
    GLib.Test.init (ref args);
    // 测试临时目录（异步加载/保存用例需要）
    GLib.DirUtils.create_with_parents ("/tmp/opencode/wp1-verify", 0755);
    GLib.Test.add_func ("/test_roundtrip_all_encodings", test_roundtrip_all_encodings);
    GLib.Test.add_func ("/test_document_apply_load", test_document_apply_load);
    GLib.Test.add_func ("/test_document_set_encoding", test_document_set_encoding);
    GLib.Test.add_func ("/test_document_set_newline", test_document_set_newline);
    GLib.Test.add_func ("/test_loader_utf8_success", test_loader_utf8_success);
    GLib.Test.add_func ("/test_loader_binary_rejected", test_loader_binary_rejected);
    GLib.Test.add_func ("/test_loader_file_too_large", test_loader_file_too_large);
    GLib.Test.add_func ("/test_loader_need_confirm", test_loader_need_confirm);
    GLib.Test.add_func ("/test_loader_overlong_line_need_confirm", test_loader_overlong_line_need_confirm);
    GLib.Test.add_func ("/test_loader_forced_encoding", test_loader_forced_encoding);
    GLib.Test.add_func ("/test_saver_save_bytes", test_saver_save_bytes);
    GLib.Test.add_func ("/test_saver_save_document_utf8", test_saver_save_document_utf8);
    GLib.Test.add_func ("/test_saver_save_document_gbk", test_saver_save_document_gbk);
    GLib.Test.add_func ("/test_saver_save_document_crlf", test_saver_save_document_crlf);
    GLib.Test.add_func ("/test_saver_save_document_null_target", test_saver_save_document_null_target);
    return GLib.Test.run ();
  }
}
