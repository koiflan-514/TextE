/* file-limits.vala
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
  /** 大文件阈值与采样大小配置。
   *  契约常量为默认值，实例属性可覆盖（供设置对话框高级项使用）。 */
  public class FileLimits : GLib.Object {
    /** 正常加载上限（超过则需确认）。 */
    public const int64 SOFT_MAX_BYTES = 8 * 1024 * 1024;
    /** 硬上限（超过则立即拒绝）。 */
    public const int64 HARD_MAX_BYTES = 64 * 1024 * 1024;
    /** 单行最大字符数（超过则关高亮/需确认）。 */
    public const int MAX_LINE_LENGTH = 65536;
    /** 最大行数（超过则关高亮）。 */
    public const int MAX_LINE_COUNT = 750000;
    /** 二进制判定采样字节数。 */
    public const int BINARY_SAMPLE_BYTES = 8 * 1024;
    /** 编码检测采样字节数。 */
    public const int ENCODING_SAMPLE_BYTES = 64 * 1024;
    /** 高亮降级阈值（字节数）。 */
    public const int HIGHLIGHT_MAX_BYTES = 2 * 1024 * 1024;

    public int64 soft_max_bytes { get; set; }
    public int64 hard_max_bytes { get; set; }
    public int max_line_length { get; set; }
    public int max_line_count { get; set; }

    /** 以契约常量初始化各阈值。 */
    public FileLimits () {
      soft_max_bytes = SOFT_MAX_BYTES;
      hard_max_bytes = HARD_MAX_BYTES;
      max_line_length = MAX_LINE_LENGTH;
      max_line_count = MAX_LINE_COUNT;
    }

    /** SOFT < size <= HARD 时返回 true（需弹确认框）。 */
    public bool need_confirm (int64 size) {
      return size > soft_max_bytes && size <= hard_max_bytes;
    }

    /** size > HARD 时返回 true（立即拒绝，不加载）。 */
    public bool too_large (int64 size) {
      return size > hard_max_bytes;
    }
  }
}
