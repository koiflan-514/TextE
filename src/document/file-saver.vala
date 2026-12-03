/* file-saver.vala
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
  /** 文件保存器：换行转换 → 编码 → 原子写。
   *  不使用 GtkSource.FileSaver；原子写经 GFile.replace_contents
   *  （内部临时文件 + rename），避免写一半损坏原文件。 */
  public class FileSaver : GLib.Object {
    private EncodingDetector enc;

    public FileSaver (EncodingDetector enc) {
      this.enc = enc;
    }

    /** 原子写入字节数据到目标文件。
     *  @param target 目标文件。
     *  @param data 待写字节。
     *  @param cancellable 取消令牌。
     *  @throws GLib.Error 写入失败时抛出。 */
    public async bool save_bytes (GLib.File target, uint8[] data,
                                 Cancellable? cancellable) throws GLib.Error {
      string? new_etag = null;
      // replace_contents 原子写：临时文件 + rename，覆盖已有文件或新建
      yield target.replace_contents_async (data, null, false,
                                           GLib.FileCreateFlags.NONE,
                                           cancellable, out new_etag);
      return true;
    }

    /** 保存文档：取 buffer.text → 换行转换 → 编码 → 原子写。
     *  @param doc 待保存文档。
     *  @param target 目标文件；null 时返回 false（应转另存为）。
     *  @param override_encoding 覆盖编码（null 沿用 doc.encoding）。
     *  @param override_bom 覆盖 BOM（null 沿用 doc.has_bom）。
     *  @param override_newline 覆盖换行（null 沿用 doc.newline_type）。
     *  @param cancellable 取消令牌。
     *  @throws GLib.Error 编码失败或写入失败时抛出。 */
    public async bool save_document (TextE.Document doc,
                                     GLib.File? target,
                                     string? override_encoding,
                                     bool? override_bom,
                                     string? override_newline,
                                     Cancellable? cancellable) throws GLib.Error {
      if (target == null) {
        // 无路径：保存操作无法执行，交由调用方转另存为
        return false;
      }
      var encoding = override_encoding ?? doc.encoding;
      var bom = override_bom ?? doc.has_bom;
      var newline = override_newline ?? doc.newline_type;

      // 1. 取内容并做换行转换（内部统一 \n，保存时按记录写回）
      var text = doc.buffer.text;
      var converted = convert_newlines (text, newline);

      // 2. 编码为目标字节
      uint8[] bytes = null;
      if (!enc.encode (converted, encoding, bom, out bytes)) {
        throw new GLib.Error.literal (GLib.IOError.quark (),
                                      (int) GLib.IOError.FAILED,
                                      _("无法以 %s 编码保存文件").printf (encoding));
      }

      // 3. 原子写
      return yield save_bytes (target, bytes, cancellable);
    }

    /** 将 \n 按目标换行类型转换：lf 不变，crlf → \r\n，cr → \r。 */
    private static string convert_newlines (string text, string newline) {
      if (newline == "lf") {
        return text;
      }
      if (newline == "crlf") {
        return text.replace ("\n", "\r\n");
      }
      if (newline == "cr") {
        return text.replace ("\n", "\r");
      }
      return text;
    }
  }
}
