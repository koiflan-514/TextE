/* encoding-dialog.vala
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
     * “选择编码”对话框（参照 Mousepad EncodingDialog 的信息层级）。
     *
     * - 把候选编码分成“可完整转换 / 可部分转换”两组；
     * - 默认选中系统/历史/自动检测结果（current_encoding）；
     * - 提供搜索框与首行内容预览，便于用户判断。
     *
     * 一次性使用：choose() 返回用户选定的 iconv 编码名；取消返回 null。
     */
    public class EncodingDialog : GLib.Object {
        private class EncodingItem : GLib.Object {
            public string charset;
            public bool complete;
            public EncodingItem (string charset, bool complete) {
                this.charset = charset;
                this.complete = complete;
            }
        }

        private Gtk.Window? parent;
        private EncodingDetector detector;
        private uint8[] head;
        private string? current_encoding;

        private Gtk.Window window;
        private Gtk.SearchEntry filter_entry;
        private Gtk.ListBox complete_list;
        private Gtk.ListBox partial_list;
        private Gtk.Label partial_title;
        private Gtk.Label preview_label;
        private Gtk.Button select_button;
        private Gtk.Label selected_label;

        private GLib.GenericArray<EncodingItem> items;
        private GLib.HashTable<Gtk.ListBoxRow, string> row_charsets;
        private string? selected_charset;
        private string? result;
        private bool finished;
        private GLib.MainLoop loop;

        /**
         * @param parent 父窗口；可为 null
         * @param detector 编码检测器（判断可转换性并解码预览）
         * @param head 文件采样头（≤ 64 KiB）
         * @param current_encoding 默认高亮编码（当前/自动检测结果）；可为 null
         */
        public EncodingDialog (Gtk.Window? parent, TextE.EncodingDetector detector,
                               uint8[] head, string? current_encoding) {
            this.parent = parent;
            this.detector = detector;
            this.head = head;
            this.current_encoding = current_encoding;
            this.items = new GLib.GenericArray<EncodingItem> ();
            this.row_charsets = new GLib.HashTable<Gtk.ListBoxRow, string> (null, null);
            this.loop = new GLib.MainLoop ();

            this.build_ui ();
            this.collect_candidates ();
            this.populate ();
        }

        /**
         * 显示对话框并等待用户选择。
         * @return 选定的 iconv 编码名；取消返回 null
         */
        public async string? choose () {
            this.window.present ();
            this.loop.run ();
            return this.result;
        }

        /* ---------------------------------------------------------------- UI */

        private void build_ui () {
            window = new Gtk.Window ();
            window.title = _("选择编码");
            window.modal = true;
            window.default_width = 460;
            window.default_height = 520;
            window.destroy_with_parent = true;
            if (parent != null) {
                window.transient_for = parent;
            }

            var header = new Gtk.HeaderBar ();
            var cancel_button = new Gtk.Button.with_label (_("_取消"));
            cancel_button.clicked.connect (() => {
                on_cancel ();
            });
            header.pack_start (cancel_button);

            select_button = new Gtk.Button.with_label (_("_确定"));
            select_button.add_css_class ("suggested-action");
            select_button.tooltip_text = _("使用所选编码解码并重新打开文件");
            select_button.sensitive = false;
            select_button.clicked.connect (() => {
                on_accept ();
            });
            header.pack_end (select_button);

            window.titlebar = header;

            var root = new Gtk.Box (Gtk.Orientation.VERTICAL, 8);
            root.margin_top = root.margin_bottom = root.margin_start = root.margin_end = 12;

            var hint = new Gtk.Label (_("请选择用于解码文件的编码。如果预览中文字不正确，请尝试其他编码。"));
            hint.wrap = true;
            hint.xalign = 0.0f;
            hint.add_css_class ("dim-label");
            root.append (hint);

            filter_entry = new Gtk.SearchEntry ();
            filter_entry.placeholder_text = _("搜索编码…");
            filter_entry.search_changed.connect (() => {
                populate ();
            });
            root.append (filter_entry);

            var complete_title = new Gtk.Label (_("可完整转换"));
            complete_title.xalign = 0.0f;
            complete_title.add_css_class ("heading");
            root.append (complete_title);

            complete_list = make_list ();
            var complete_scroll = new Gtk.ScrolledWindow ();
            complete_scroll.child = complete_list;
            complete_scroll.vexpand = true;
            complete_scroll.has_frame = true;
            root.append (complete_scroll);

            partial_title = new Gtk.Label (_("可部分转换"));
            partial_title.xalign = 0.0f;
            partial_title.add_css_class ("heading");
            partial_title.margin_top = 4;
            root.append (partial_title);

            partial_list = make_list ();
            var partial_scroll = new Gtk.ScrolledWindow ();
            partial_scroll.child = partial_list;
            partial_scroll.has_frame = true;
            partial_scroll.vexpand = true;
            partial_scroll.set_size_request (-1, 120);
            root.append (partial_scroll);

            root.append (new Gtk.Separator (Gtk.Orientation.HORIZONTAL));

            var preview_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            selected_label = new Gtk.Label ("");
            selected_label.add_css_class ("dim-label");
            selected_label.add_css_class ("caption");
            preview_label = new Gtk.Label ("");
            preview_label.ellipsize = Pango.EllipsizeMode.END;
            preview_label.xalign = 0.0f;
            preview_label.hexpand = true;
            preview_label.add_css_class ("monospace");
            preview_box.append (selected_label);
            preview_box.append (preview_label);
            root.append (preview_box);

            window.child = root;

            window.close_request.connect (() => {
                on_cancel ();
                return true;
            });
        }

        private Gtk.ListBox make_list () {
            var list = new Gtk.ListBox ();
            list.selection_mode = Gtk.SelectionMode.SINGLE;
            list.activate_on_single_click = true;
            list.add_css_class ("texte-encoding-list");
            list.row_activated.connect ((row) => {
                use_row (list, row);
            });
            list.row_selected.connect ((row) => {
                if (row != null) {
                    use_row (list, row);
                }
            });
            return list;
        }

        /* ------------------------------------------------------- 候选与填充 */

        /**
         * 收集候选编码并判定“可完整转换 / 可部分转换”。
         * 完整 = 整个采样头解码后再编码，字节序列完全一致（无损往返）。
         */
        private void collect_candidates () {
            var seen = new GLib.HashTable<string, bool> (str_hash, str_equal);
            var order = EncodingTable.candidate_order ();
            var common = EncodingTable.common_encodings ();

            foreach (var enc in order) {
                add_candidate (seen, enc);
            }
            foreach (var enc in common) {
                add_candidate (seen, enc);
            }

            // 检测器额外推荐（含 uchardet 命中与候选尝试结果）。
            string[] partial = {};
            var extra = detector.try_candidates (head, out partial);
            foreach (var enc in extra) {
                add_candidate (seen, enc);
            }
            foreach (var enc in partial) {
                add_candidate (seen, enc);
            }

            if (current_encoding != null) {
                add_candidate (seen, current_encoding);
            }
        }

        private void add_candidate (GLib.HashTable<string, bool> seen, string? enc) {
            if (enc == null || enc == "") {
                return;
            }
            string key = enc.up ();
            if (seen.contains (key)) {
                return;
            }
            seen.insert (key, true);
            items.add (new EncodingItem (enc, is_lossless (enc)));
        }

        /** 采样头在该编码下解码→编码往返是否字节一致。 */
        private bool is_lossless (string enc) {
            string text;
            if (!detector.decode (head, enc, false, out text)) {
                return false;
            }
            uint8[] encoded;
            if (!detector.encode (text, enc, false, out encoded)) {
                return false;
            }
            if (encoded.length != head.length) {
                return false;
            }
            for (int i = 0; i < encoded.length; i++) {
                if (encoded[i] != head[i]) {
                    return false;
                }
            }
            return true;
        }

        private void populate () {
            var filter = filter_entry.text.strip ().down ();

            clear_list (complete_list);
            clear_list (partial_list);

            bool has_partial = false;
            for (int i = 0; i < items.length; i++) {
                var item = items[i];
                var display = EncodingTable.display_name (item.charset);
                if (filter != "" && !display.down ().contains (filter)
                    && !item.charset.down ().contains (filter)) {
                    continue;
                }
                var row = make_row (display, item);
                if (item.complete) {
                    complete_list.append (row);
                } else {
                    has_partial = true;
                    partial_list.append (row);
                }
            }
            partial_title.visible = has_partial;

            // 默认选中：当前编码 → 自动检测结果 → 第一项
            var auto_best = current_encoding;
            if (auto_best == null) {
                string? bom_name = null;
                var detection = detector.detect (head, out bom_name);
                auto_best = detection.charset;
            }
            if (auto_best != null && select_in (complete_list, auto_best)) {
                return;
            }
            if (auto_best != null && select_in (partial_list, auto_best)) {
                return;
            }
            var first = complete_list.get_first_child () ?? partial_list.get_first_child ();
            if (first != null) {
                var list = first.parent == partial_list ? partial_list : complete_list;
                list.select_row ((Gtk.ListBoxRow) first);
            } else {
                use_row (null, null);
            }
        }

        private Gtk.ListBoxRow make_row (string display, EncodingItem item) {
            var box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 8);
            var label = new Gtk.Label (display);
            label.xalign = 0.0f;
            label.hexpand = true;
            box.append (label);
            var code = new Gtk.Label (item.charset);
            code.add_css_class ("dim-label");
            code.add_css_class ("caption");
            box.append (code);

            var row = new Gtk.ListBoxRow ();
            row.child = box;
            row.tooltip_text = item.charset;
            row_charsets.insert (row, item.charset);
            return row;
        }

        private void clear_list (Gtk.ListBox list) {
            Gtk.Widget? child = list.get_first_child ();
            while (child != null) {
                var next = child.get_next_sibling ();
                row_charsets.remove ((Gtk.ListBoxRow) child);
                list.remove (child);
                child = next;
            }
        }

        private bool select_in (Gtk.ListBox list, string charset) {
            string want = charset.up ();
            Gtk.Widget? child = list.get_first_child ();
            while (child != null) {
                var row = child as Gtk.ListBoxRow;
                if (row != null) {
                    var actual = row_charsets.lookup (row);
                    if (actual != null && actual.up () == want) {
                        list.select_row (row);
                        return true;
                    }
                }
                child = child.get_next_sibling ();
            }
            return false;
        }

        /* ------------------------------------------------------------ 交互 */

        private void use_row (Gtk.ListBox? list, Gtk.ListBoxRow? row) {
            if (row == null || list == null) {
                selected_charset = null;
                select_button.sensitive = false;
                preview_label.label = "";
                selected_label.label = "";
                return;
            }
            var charset = row_charsets.lookup (row);
            if (charset == null) {
                return;
            }
            selected_charset = charset;
            select_button.sensitive = true;
            selected_label.label = EncodingTable.display_name (charset);

            string text;
            if (detector.decode (head, charset, false, out text)) {
                int nl = text.index_of_char ('\n');
                string first = nl >= 0 ? text.substring (0, nl) : text;
                first = first.strip ();
                if (first.length > 120) {
                    first = first.substring (0, 120) + "…";
                }
                preview_label.label = first;
            } else {
                preview_label.label = _("（此编码无法解码该文件）");
            }
        }

        private void on_accept () {
            if (selected_charset == null) {
                return;
            }
            result = selected_charset;
            finish ();
        }

        private void on_cancel () {
            result = null;
            finish ();
        }

        private void finish () {
            if (finished) {
                return;
            }
            finished = true;
            window.destroy ();
            loop.quit ();
        }
    }
}
