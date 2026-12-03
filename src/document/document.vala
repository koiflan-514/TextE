/* document.vala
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
  /** 文档：文件状态的唯一真相，组合持有 GtkSource.Buffer（非子类化）。
   *  记录编码/换行/BOM/content-type/外部修改等状态；视图挂在 buffer 上。
   *
   *  注：契约中 file/encoding/newline_type/externally_modified 同时声明了
   *  `{ get; private set; }` 属性与显式 set_* 方法，Vala 会为属性生成
   *  私有 set_* 访问器而与显式方法重定义冲突；此处以私有字段 + 只读属性
   *  + 显式 setter 实现，对外 API 与契约一致。 */
  public class Document : GLib.Object {
    /** 显示与高亮宿主缓冲区。 */
    private GtkSource.Buffer _buffer;
    public GtkSource.Buffer buffer { get { return _buffer; } }

    private GLib.File? _file;
    public GLib.File? file { get { return _file; } }

    private string _encoding;
    public string encoding { get { return _encoding; } }

    public bool has_bom { get; private set; }

    private string _newline_type;
    public string newline_type { get { return _newline_type; } }

    public string? content_type { get; private set; }

    private bool _externally_modified;
    public bool externally_modified { get { return _externally_modified; } }

    private FileLimits _limits;
    public FileLimits limits { get { return _limits; } }

    /** 创建空文档：UTF-8 / LF / 无 BOM，buffer 开启撤销。
     *  @param limits 大文件阈值，为 null 时取默认 FileLimits。 */
    public Document (FileLimits? limits = null) {
      this._buffer = new GtkSource.Buffer (null);
      this._buffer.enable_undo = true;
      this._encoding = "UTF-8";
      this.has_bom = false;
      this._newline_type = "lf";
      this.content_type = null;
      this._externally_modified = false;
      this._limits = limits ?? new FileLimits ();
    }

    /** 将加载结果写入缓冲区并记录文件状态。
     *  @param result FileLoader 返回的加载结果（SUCCESS 时 text 有效）。 */
    public void apply_load (TextE.LoadResult result) {
      this._buffer.text = result.text;
      this._encoding = result.encoding;
      this.has_bom = result.has_bom;
      this._newline_type = result.newline_type;
      this.content_type = result.content_type;
      this._externally_modified = false;
      this.encoding_changed ();
      this.newline_changed ();
    }

    /** 设置当前编码与 BOM 标记。 */
    public void set_encoding (string encoding, bool has_bom) {
      this._encoding = encoding;
      this.has_bom = has_bom;
      this.encoding_changed ();
    }

    /** 设置换行类型（"lf"|"crlf"|"cr"）。 */
    public void set_newline_type (string newline_type) {
      this._newline_type = newline_type;
      this.newline_changed ();
    }

    /** 设置关联文件（null 表示未保存到磁盘）。 */
    public void set_file (GLib.File? file) {
      this._file = file;
    }

    /** 标记/清除外部修改。 */
    public void set_externally_modified (bool value) {
      this._externally_modified = value;
    }

    public signal void encoding_changed ();
    public signal void newline_changed ();
  }
}
