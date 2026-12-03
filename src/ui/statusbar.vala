/* statusbar.vala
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
    /**
     * 编辑器底部状态栏（SPEC FR-12）。
     *
     * 左右两段布局：
     *   左：`第 X 行，第 Y 列` · `选区 N`
     *   右：高亮关闭提示 · 编码（可点）· 换行符（可点）· `共 N 个字符`
     *
     * 实现：本类继承 Gtk.Box 并直接向自身追加子控件；因 Gtk.Box 的布局管理器
     * 只处理“自身添加的子控件”，无需自定义 measure/allocate，天然支持键盘焦点。
     */
    public class StatusBar : Gtk.Box {
        private Gtk.Label position_label;
        private Gtk.Label selection_label;
        private Gtk.Button encoding_button;
        private Gtk.Button newline_button;
        private Gtk.Label total_label;
        private Gtk.Label hint_label;

        private TextE.Document? document;
        private Gtk.TextView? view;
        private ulong buffer_cursor_handler = 0;
        private ulong buffer_selection_handler = 0;
        private bool updating = false;

        /** 用户点击了编码标签。 */
        public signal void encoding_clicked ();
        /** 用户点击了换行符标签。 */
        public signal void newline_clicked ();

        public StatusBar () {
            Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 10);
            margin_start = margin_end = 10;
            margin_top = margin_bottom = 3;
            add_css_class ("texte-statusbar");
            build_children ();
        }

        ~StatusBar () {
            unbind_buffer ();
        }

        private void build_children () {
            hint_label = new Gtk.Label ("");
            hint_label.add_css_class ("texte-status-hint");
            hint_label.add_css_class ("warning");
            hint_label.xalign = 0.0f;
            hint_label.visible = false;

            position_label = make_label ();
            selection_label = make_label ();
            encoding_button = make_button ();
            encoding_button.tooltip_text = _("点击选择编码并以该编码重新打开");
            encoding_button.clicked.connect (() => {
                encoding_clicked ();
            });
            newline_button = make_button ();
            newline_button.tooltip_text = _("点击切换换行符");
            newline_button.clicked.connect (() => {
                newline_clicked ();
            });
            total_label = make_label ();

            append (position_label);
            append (make_separator ());
            append (selection_label);

            var spacer = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 0);
            spacer.hexpand = true;
            append (spacer);

            append (hint_label);
            append (encoding_button);
            append (make_dot ());
            append (newline_button);
            append (make_dot ());
            append (total_label);
        }

        private Gtk.Label make_label () {
            var label = new Gtk.Label ("");
            label.add_css_class ("caption");
            return label;
        }

        private Gtk.Button make_button () {
            var button = new Gtk.Button ();
            button.add_css_class ("flat");
            button.add_css_class ("texte-statusbutton");
            var label = new Gtk.Label ("");
            label.add_css_class ("caption");
            button.child = label;
            return button;
        }

        private Gtk.Separator make_separator () {
            var sep = new Gtk.Separator (Gtk.Orientation.VERTICAL);
            sep.add_css_class ("texte-status-sep");
            return sep;
        }

        private Gtk.Widget make_dot () {
            var label = new Gtk.Label ("·");
            label.add_css_class ("caption");
            label.add_css_class ("dim-label");
            return label;
        }

        /**
         * 绑定文档与视图。重复绑定会自动解绑旧的缓冲区。
         * @param doc 文档（其 buffer 内容/信号来源）
         * @param view 视图（传 GtkSource.View，其子类；用于光标位置与选区）
         */
        public void bind (TextE.Document doc, Gtk.TextView view) {
            unbind_buffer ();
            this.document = doc;
            this.view = view;

            buffer_cursor_handler = doc.buffer.notify["cursor-position"].connect (() => {
                update_all ();
            });
            buffer_selection_handler = doc.buffer.notify["has-selection"].connect (() => {
                update_all ();
            });
            doc.encoding_changed.connect (() => {
                update_encoding ();
            });
            doc.newline_changed.connect (() => {
                update_newline ();
            });

            update_all ();
        }

        private void unbind_buffer () {
            if (document != null && buffer_cursor_handler != 0) {
                document.buffer.disconnect (buffer_cursor_handler);
                buffer_cursor_handler = 0;
            }
            if (document != null && buffer_selection_handler != 0) {
                document.buffer.disconnect (buffer_selection_handler);
                buffer_selection_handler = 0;
            }
        }

        /** 大文件降级提示：true 显示“已为性能关闭高亮”。 */
        public void set_highlight_off_hint (bool off) {
            hint_label.label = off ? _("已为性能关闭高亮") : "";
            hint_label.visible = off;
        }

        /** 编码标签控件：供 Page 把编码选择弹出菜单锚定到它上面。 */
        public Gtk.Widget encoding_button_widget {
            get { return encoding_button; }
        }

        /** 换行标签控件：供 Page 把换行选择弹出菜单锚定到它上面。 */
        public Gtk.Widget newline_button_widget {
            get { return newline_button; }
        }

        private void update_all () {
            if (updating) {
                return;
            }
            updating = true;

            update_position ();
            update_selection ();
            update_encoding ();
            update_newline ();
            update_total ();

            updating = false;
        }

        private void update_position () {
            var label_text = "";
            if (document != null && view != null) {
                Gtk.TextIter iter;
                document.buffer.get_iter_at_mark (out iter, document.buffer.get_insert ());
                int line = iter.get_line ();
                int column = iter.get_line_offset ();
                label_text = _("第 %d 行，第 %d 列").printf (line + 1, column + 1);
            }
            position_label.label = label_text;
        }

        private void update_selection () {
            var label_text = "";
            if (document != null) {
                Gtk.TextIter start;
                Gtk.TextIter end;
                if (document.buffer.get_selection_bounds (out start, out end)) {
                    var chars = end.get_offset () - start.get_offset ();
                    label_text = _("已选择 %d 个字符").printf (chars);
                }
            }
            selection_label.label = label_text;
        }

        private void update_encoding () {
            var label_text = "";
            if (document != null) {
                label_text = EncodingTable.display_name (document.encoding);
                if (document.has_bom) {
                    label_text += " (BOM)";
                }
            }
            var label = encoding_button.child as Gtk.Label;
            if (label != null) {
                label.label = label_text;
            }
        }

        private void update_newline () {
            var label_text = "";
            if (document != null) {
                label_text = newline_display_name (document.newline_type);
            }
            var label = newline_button.child as Gtk.Label;
            if (label != null) {
                label.label = label_text;
            }
        }

        private void update_total () {
            var label_text = "";
            if (document != null) {
                int64 total = document.buffer.get_char_count ();
                label_text = _("共 %s 个字符").printf (format_count (total));
            }
            total_label.label = label_text;
        }

        /** 换行类型的本地化显示名：LF / CRLF / CR。 */
        private static string newline_display_name (string newline_type) {
            switch (newline_type.down ()) {
            case "crlf":
                return "Windows (CRLF)";
            case "cr":
                return "Classic Mac (CR)";
            case "lf":
            default:
                return "Unix (LF)";
            }
        }

        /** 大数字加千位分隔，提升可读性。 */
        private static string format_count (int64 value) {
            string raw = value.to_string ();
            bool negative = raw.has_prefix ("-");
            string digits = negative ? raw.substring (1) : raw;
            var out_str = new GLib.StringBuilder ();
            if (negative) {
                out_str.append_c ('-');
            }
            int len = digits.length;
            for (int i = 0; i < len; i++) {
                if (i > 0 && (len - i) % 3 == 0) {
                    out_str.append_c (',');
                }
                out_str.append_c (digits[i]);
            }
            return out_str.str;
        }
    }
}
