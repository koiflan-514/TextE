/* file-loader.vala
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
  /** 文件加载结果分类。 */
  public enum LoadOutcome {
    SUCCESS, BINARY_REJECTED, FILE_TOO_LARGE, NEED_CONFIRM,
    ENCODING_UNDETECTED, ERROR
  }

  /** 文件加载结果。 */
  public struct LoadResult {
    public LoadOutcome outcome;
    public string encoding;
    public bool has_bom;
    /** "lf"|"crlf"|"cr" */
    public string newline_type;
    /** SUCCESS 时有效（UTF-8，换行已归一为 \n）。 */
    public string text;
    public int64 file_size;
    public string? content_type;
    /** 面向用户的中文提示（可为 null）。 */
    public string? detail;
  }

  /** 文件加载器：采样头判定 + 全量解码。
   *  probe_and_read 只读采样头（不读全文），NEED_CONFIRM 时不读全文；
   *  read_confirmed 才全量解码。绝不截断加载。 */
  public class FileLoader : GLib.Object {
    private FileLimits limits;
    private EncodingDetector enc;
    private BinaryDetector bin;

    public FileLoader (FileLimits limits, EncodingDetector enc, BinaryDetector bin) {
      this.limits = limits;
      this.enc = enc;
      this.bin = bin;
    }

    /** 探测并读取文件：采样头判定二进制/编码/大文件，小文件直接解码返回。
     *  @param file 目标文件。
     *  @param forced_encoding 强制编码（非 null 时跳过自动检测）。
     *  @param cancellable 取消令牌。 */
    public async LoadResult probe_and_read (GLib.File file,
                                            string? forced_encoding,
                                            Cancellable? cancellable) {
      // 1. 查询文件信息（大小 + content-type）
      GLib.FileInfo info;
      try {
        info = yield file.query_info_async ("standard::size,standard::content-type",
                                            GLib.FileQueryInfoFlags.NONE, GLib.Priority.DEFAULT,
                                            cancellable);
      } catch (GLib.Error e) {
        return make_result (LoadOutcome.ERROR, "UTF-8", false, "lf", "", 0, null,
                            _("读取文件信息失败"));
      }
      var size = info.get_size ();
      var ct = info.get_content_type ();

      // 2. 大文件硬上限：立即拒绝
      if (limits.too_large (size)) {
        return make_result (LoadOutcome.FILE_TOO_LARGE, "UTF-8", false, "lf", "", size, ct,
                            _("文件过大（%s 字节），为保护性能不予打开").printf (size.to_string ()));
      }

      // 3. 读取采样头：编码 64 KiB / 二进制 8 KiB；超长行需再多读 1 字节
      //    （否则 64 KiB 采样永远无法超过 65536 阈值，AC-6.3 失效）
      if (size == 0) {
        // 空文件：直接成功
        return make_result (LoadOutcome.SUCCESS, "UTF-8", false, "lf", "", size, ct, null);
      }
      var sample_need = (int64) FileLimits.ENCODING_SAMPLE_BYTES;
      if (limits.max_line_length > 0 && (int64) limits.max_line_length + 1 > sample_need) {
        sample_need = (int64) limits.max_line_length + 1;
      }
      var sample_size = (int) (sample_need < size ? sample_need : size);
      uint8[] head = null;
      try {
        var stream = yield file.read_async (GLib.Priority.DEFAULT, cancellable);
        var head_bytes = yield stream.read_bytes_async ((size_t) sample_size,
                                                        GLib.Priority.DEFAULT,
                                                        cancellable);
        head = head_bytes.get_data ();
        try {
          yield stream.close_async (GLib.Priority.DEFAULT, cancellable);
        } catch (GLib.Error e) {
          // 关闭失败不影响已读取的采样内容
        }
      } catch (GLib.Error e) {
        return make_result (LoadOutcome.ERROR, "UTF-8", false, "lf", "", size, ct,
                            _("读取文件内容失败"));
      }
      if (head == null) {
        head = new uint8[0];
      }
      // 编码检测严格只用前 64 KiB；二进制判定只用前 8 KiB
      uint8[] enc_head = head.length > FileLimits.ENCODING_SAMPLE_BYTES
        ? head[0:FileLimits.ENCODING_SAMPLE_BYTES] : head;
      uint8[] bin_head = head.length > FileLimits.BINARY_SAMPLE_BYTES
        ? head[0:FileLimits.BINARY_SAMPLE_BYTES] : head;

      // 4. 二进制三级判定
      if (bin.looks_binary (bin_head, ct)) {
        return make_result (LoadOutcome.BINARY_REJECTED, "UTF-8", false, "lf", "", size, ct,
                            _("该文件疑似二进制文件，TextE 不支持编辑"));
      }

      // 5. 编码识别
      string encoding;
      bool has_bom;
      string? short_hint = null;
      if (forced_encoding != null) {
        encoding = forced_encoding;
        var bom = detect_bom (enc_head);
        // 强制重开：BOM 类型与强制编码一致时保留，否则剥离；
        // "UTF-8-BOM" 为展示用伪编码名，恒带 BOM。
        has_bom = (encoding == "UTF-8-BOM" || (bom != null && bom == forced_encoding));
      } else {
        string? bom_name = null;
        var detection = enc.detect (enc_head, out bom_name);
        if (detection.charset == null) {
          // 无法判定：短文本（< 32 字节）回退 UTF-8 继续解码（不得返回空文本）
          if (enc_head.length < 32) {
            short_hint = _("编码检测不可靠，已按 UTF-8 打开，可手动切换编码");
            encoding = "UTF-8";
            has_bom = false;
          } else {
            return make_result (LoadOutcome.ENCODING_UNDETECTED, "UTF-8", false, "lf", "",
                                size, ct, _("无法自动识别编码，请手动选择"));
          }
        } else {
          encoding = detection.charset;
          has_bom = detection.has_bom;
        }
      }

      // 6. 大文件确认 / 超长行确认（不读全文）
      if (limits.need_confirm (size)) {
        return make_result (LoadOutcome.NEED_CONFIRM, encoding, has_bom, "lf", "", size, ct,
                            _("文件较大（%s 字节），可能影响性能，是否继续打开？").printf (size.to_string ()));
      }
      if (has_overlong_line (head, limits.max_line_length)) {
        return make_result (LoadOutcome.NEED_CONFIRM, encoding, has_bom, "lf", "", size, ct,
                            _("文件存在超长行，可能影响性能，是否继续打开？"));
      }

      // 7. 小文件：读全文解码
      return yield read_full_and_decode (file, encoding, has_bom, size, ct, short_hint, cancellable);
    }

    /** 用户确认后（或编码已选定）全量读取并解码。
     *  @param file 目标文件。
     *  @param chosen_encoding 选定编码（null 时默认 UTF-8）。
     *  @param cancellable 取消令牌。 */
    public async LoadResult read_confirmed (GLib.File file,
                                            string? chosen_encoding,
                                            Cancellable? cancellable) {
      var encoding = chosen_encoding ?? "UTF-8";
      uint8[] full = null;
      string? etag = null;
      try {
        yield file.load_contents_async (cancellable, out full, out etag);
      } catch (GLib.Error e) {
        return make_result (LoadOutcome.ERROR, encoding, false, "lf", "", 0, null,
                            _("读取文件内容失败"));
      }
      if (full == null) {
        full = new uint8[0];
      }

      // 检测 BOM（与选定编码一致时保留；"UTF-8-BOM" 恒带 BOM）
      var bom = detect_bom (full);
      var has_bom = (encoding == "UTF-8-BOM" || (bom != null && bom == encoding));

      var decoded = "";
      if (!enc.decode (full, encoding, has_bom, out decoded)) {
        return make_result (LoadOutcome.ENCODING_UNDETECTED, encoding, has_bom, "lf", "",
                            (int64) full.length, null,
                            _("无法以 %s 编码解码文件内容").printf (encoding));
      }
      var newline = detect_newline_type (decoded);
      var normalized = normalize_newlines (decoded);
      return make_result (LoadOutcome.SUCCESS, encoding, has_bom, newline, normalized,
                          (int64) full.length, null, null);
    }

    /* ---- 私有辅助 ---- */

    private async LoadResult read_full_and_decode (GLib.File file, string encoding,
                                                   bool has_bom, int64 size,
                                                   string? ct, string? detail,
                                                   Cancellable? cancellable) {
      uint8[] full = null;
      string? etag = null;
      try {
        yield file.load_contents_async (cancellable, out full, out etag);
      } catch (GLib.Error e) {
        return make_result (LoadOutcome.ERROR, encoding, has_bom, "lf", "", size, ct,
                            _("读取文件内容失败"));
      }
      if (full == null) {
        full = new uint8[0];
      }
      var decoded = "";
      if (!enc.decode (full, encoding, has_bom, out decoded)) {
        return make_result (LoadOutcome.ENCODING_UNDETECTED, encoding, has_bom, "lf", "", size, ct,
                            _("无法以 %s 编码解码文件内容").printf (encoding));
      }
      var newline = detect_newline_type (decoded);
      var normalized = normalize_newlines (decoded);
      return make_result (LoadOutcome.SUCCESS, encoding, has_bom, newline, normalized,
                          size, ct, detail);
    }

    private static LoadResult make_result (LoadOutcome outcome, string encoding, bool has_bom,
                                           string newline, string text, int64 size,
                                           string? ct, string? detail) {
      var r = LoadResult ();
      r.outcome = outcome;
      r.encoding = encoding;
      r.has_bom = has_bom;
      r.newline_type = newline;
      r.text = text;
      r.file_size = size;
      r.content_type = ct;
      r.detail = detail;
      return r;
    }

    /** 检测采样头 BOM，返回编码名（无 BOM 返回 null）。 */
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

    /** 按首个换行序列判定 LF/CRLF/CR；无换行默认 LF。 */
    private static string detect_newline_type (string text) {
      for (var i = 0; i < text.length; i++) {
        if (text[i] == '\r') {
          if (i + 1 < text.length && text[i + 1] == '\n') {
            return "crlf";
          }
          return "cr";
        }
        if (text[i] == '\n') {
          return "lf";
        }
      }
      return "lf";
    }

    /** 将 \r\n 与 \r 统一归一为 \n（内部统一换行，保存时按记录写回）。 */
    private static string normalize_newlines (string text) {
      // 先替换 \r\n（避免 \r\r\n），再替换剩余 \r
      var result = text.replace ("\r\n", "\n");
      result = result.replace ("\r", "\n");
      return result;
    }

    /** 检查采样头是否存在超过 max_line_length 的非换行连续段。 */
    private static bool has_overlong_line (uint8[] head, int max_line_length) {
      var run = 0;
      for (var i = 0; i < head.length; i++) {
        if (head[i] == 0x0A || head[i] == 0x0D) {
          run = 0;
        } else {
          run++;
          if (run > max_line_length) {
            return true;
          }
        }
      }
      return false;
    }
  }
}
