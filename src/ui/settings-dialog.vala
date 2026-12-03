/* settings-dialog.vala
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
     * 保存选项（另存为时选择）：编码 / 换行 / BOM。
     */
    public struct SaveOptions {
        public string encoding;
        public string newline;
        public bool bom;
    }

    /**
     * 保存选项（另存为时选择）：编码 / 换行 / BOM。
     */
    /**
     * “保存选项”对话框：另存为时选择编码/换行/BOM（SPEC FR-10）。
     *
     * choose() 返回 null 表示取消；否则返回用户确认的选项。
     */
    public class SaveOptionsDialog : GLib.Object {
        private Gtk.Window window;
        private Gtk.DropDown encoding_dropdown;
        private Gtk.DropDown newline_dropdown;
        private Gtk.Switch bom_switch;
        private GLib.List<string> enc_ids;
        private string[] newline_ids = { "lf", "crlf", "cr" };
        private SaveOptions? result = null;
        private bool finished = false;
        private GLib.MainLoop loop;

        private SaveOptionsDialog (Gtk.Window? parent, TextE.Document doc) {
            loop = new GLib.MainLoop ();
            enc_ids = new GLib.List<string> ();
            build_ui (parent, doc);
        }

        /** 打开对话框并等待用户确认；取消返回 null。 */
        public static async SaveOptions? ask (Gtk.Window? parent, TextE.Document doc) {
            var dialog = new SaveOptionsDialog (parent, doc);
            dialog.window.present ();
            dialog.loop.run ();
            return dialog.result;
        }

        private void build_ui (Gtk.Window? parent, TextE.Document doc) {
            window = new Gtk.Window ();
            window.title = _("保存选项");
            window.modal = true;
            window.resizable = false;
            window.destroy_with_parent = true;
            if (parent != null) {
                window.transient_for = parent;
            }

            var header = new Gtk.HeaderBar ();
            var cancel = new Gtk.Button.with_label (_("_取消"));
            cancel.clicked.connect (() => {
                result = null;
                finish ();
            });
            header.pack_start (cancel);
            var accept = new Gtk.Button.with_label (_("_保存"));
            accept.add_css_class ("suggested-action");
            accept.clicked.connect (() => {
                on_accept ();
            });
            header.pack_end (accept);
            window.titlebar = header;

            var grid = new Gtk.Grid ();
            grid.row_spacing = 10;
            grid.column_spacing = 12;
            grid.margin_top = grid.margin_bottom = grid.margin_start = grid.margin_end = 18;

            // 编码
            var labels = new GLib.List<string> ();
            var seen = new GLib.HashTable<string, bool> (str_hash, str_equal);
            foreach (var enc in EncodingTable.common_encodings ()) {
                if (seen.contains (enc.up ())) {
                    continue;
                }
                seen.insert (enc.up (), true);
                enc_ids.append (enc);
                labels.append (EncodingTable.display_name (enc));
            }
            if (enc_ids.find (doc.encoding) == null) {
                enc_ids.append (doc.encoding);
                labels.append (EncodingTable.display_name (doc.encoding));
            }
            encoding_dropdown = new Gtk.DropDown (new Gtk.StringList (list_to_array (labels)), null);
            int enc_index = index_of (enc_ids, doc.encoding);
            if (enc_index < 0) {
                enc_index = 0;
            }
            encoding_dropdown.selected = (uint) enc_index;
            grid.attach (make_label (_("编码")), 0, 0, 1, 1);
            grid.attach (encoding_dropdown, 1, 0, 1, 1);

            // 换行
            var nl_labels = new Gtk.StringList (null);
            nl_labels.append ("Unix (LF)");
            nl_labels.append ("Windows (CRLF)");
            nl_labels.append ("Classic Mac (CR)");
            newline_dropdown = new Gtk.DropDown (nl_labels, null);
            int nl_index = 0;
            for (int i = 0; i < newline_ids.length; i++) {
                if (newline_ids[i] == doc.newline_type) {
                    nl_index = i;
                }
            }
            newline_dropdown.selected = (uint) nl_index;
            grid.attach (make_label (_("换行符")), 0, 1, 1, 1);
            grid.attach (newline_dropdown, 1, 1, 1, 1);

            // BOM
            bom_switch = new Gtk.Switch ();
            bom_switch.active = doc.has_bom;
            bom_switch.halign = Gtk.Align.START;
            grid.attach (make_label (_("字节顺序标记（BOM）")), 0, 2, 1, 1);
            grid.attach (bom_switch, 1, 2, 1, 1);

            window.child = grid;

            window.close_request.connect (() => {
                result = null;
                finish ();
                return true;
            });
        }

        private Gtk.Widget make_label (string text) {
            var label = new Gtk.Label (text);
            label.xalign = 0.0f;
            return label;
        }

        private void on_accept () {
            var enc_index = (int) encoding_dropdown.selected;
            var nl_index = (int) newline_dropdown.selected;
            if (enc_index < 0 || enc_index >= (int) enc_ids.length ()) {
                enc_index = 0;
            }
            if (nl_index < 0 || nl_index >= newline_ids.length) {
                nl_index = 0;
            }
            var item = enc_ids.nth_data ((uint) enc_index);
            SaveOptions opts = SaveOptions () {
                encoding = item ?? "UTF-8",
                newline = newline_ids[nl_index],
                bom = bom_switch.active
            };
            result = opts;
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

        private static int index_of (GLib.List<string> list, string item) {
            int i = 0;
            foreach (var value in list) {
                if (value == item) {
                    return i;
                }
                i++;
            }
            return -1;
        }

        private static string[] list_to_array (GLib.List<string> list) {
            var result = new string[list.length ()];
            int i = 0;
            foreach (var item in list) {
                result[i++] = item;
            }
            return result;
        }
    }

    /**
     * 设置对话框（纯 GTK4，SPEC FR-15）。
     *
     * 所有控件双向绑定到 GSettings（默认 GSettingsBindFlags.DEFAULT，即读写）；
     * 修改即时生效并持久化，无需“应用”按钮；关闭即完成。
     *
     * 键名与 data/org.texte.TextE.gschema.xml 一致：
     *   font-family / font-size / show-line-numbers / wrap-lines /
     *   highlight-enabled / tab-width / highlight-current-line /
     *   theme-mode / light-scheme / dark-scheme /
     *   default-encoding / default-bom / default-newline
     */
    public class SettingsDialog : Gtk.Window {
        private GLib.Settings settings;

        public SettingsDialog (Gtk.Window? parent, GLib.Settings settings) {
            Object (transient_for: parent, modal: true, default_width: 520, default_height: 560);
            this.settings = settings;
            build_ui ();
        }

        construct {
            title = _("设置");
            add_css_class ("texte-settings");

            var header = new Gtk.HeaderBar ();
            var done = new Gtk.Button.with_label (_("_完成"));
            done.add_css_class ("suggested-action");
            done.clicked.connect (() => {
                close ();
            });
            header.pack_end (done);
            titlebar = header;
        }

        private void build_ui () {
            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.vexpand = true;
            scrolled.has_frame = false;

            var page = new Gtk.Box (Gtk.Orientation.VERTICAL, 18);
            page.margin_top = page.margin_bottom = page.margin_start = page.margin_end = 18;

            page.append (build_editor_group ());
            page.append (build_appearance_group ());
            page.append (build_new_document_group ());

            scrolled.child = page;
            child = scrolled;

            // 首个子控件获得焦点，便于键盘导航。
            page.grab_focus ();
        }

        /* ------------------------------------------------------- 编辑器 */

        private Gtk.Widget build_editor_group () {
            var group = make_group (_("编辑器"));

            /* 字体族 + 字号（用两个独立控件，避免复杂的字体选择器适配） */
            var font_entry = new Gtk.Entry ();
            font_entry.placeholder_text = _("留空使用默认等宽字体");
            font_entry.text = settings.get_string ("font-family");
            font_entry.hexpand = true;
            font_entry.changed.connect (() => {
                var value = font_entry.text.strip ();
                var current = settings.get_string ("font-family");
                if (value != current) {
                    settings.set_string ("font-family", value);
                }
            });
            group.append (make_row (_("字体族"), _("例如：Noto Sans Mono CJK SC"), font_entry));

            /* 字号 */
            var size_spin = new Gtk.SpinButton.with_range (6.0, 72.0, 1.0);
            size_spin.digits = 1;
            size_spin.hexpand = false;
            size_spin.value = settings.get_double ("font-size");
            size_spin.value_changed.connect (() => {
                var v = size_spin.value;
                if (Math.fabs (settings.get_double ("font-size") - v) > 0.001) {
                    settings.set_double ("font-size", v);
                }
            });
            group.append (make_row (_("字号"), _("单位：磅（pt）"), size_spin));

            /* 行号 */
            group.append (make_switch_row ("show-line-numbers", _("显示行号"), null));

            /* 自动换行 */
            group.append (make_switch_row ("wrap-lines", _("自动换行"), null));

            /* 高亮总开关 */
            group.append (make_switch_row ("highlight-enabled", _("语法高亮"),
                                           _("关闭后所有文本使用单一前景色显示")));

            /* 当前行高亮 */
            group.append (make_switch_row ("highlight-current-line", _("高亮当前行"), null));

            /* Tab 宽度 */
            var tab_spin = new Gtk.SpinButton.with_range (1.0, 16.0, 1.0);
            tab_spin.digits = 0;
            tab_spin.value = settings.get_uint ("tab-width");
            tab_spin.value_changed.connect (() => {
                var v = (uint) tab_spin.value;
                if (settings.get_uint ("tab-width") != v) {
                    settings.set_uint ("tab-width", v);
                }
            });
            group.append (make_row (_("制表符宽度"), _("以空格数计"), tab_spin));

            return group;
        }

        /* ------------------------------------------------------- 外观 */

        private Gtk.Widget build_appearance_group () {
            var group = make_group (_("外观"));

            /* 主题模式：跟随系统 / 浅色 / 深色 */
            var mode_combo = build_id_combo ("theme-mode",
                                             { _("跟随系统"), _("浅色"), _("深色") },
                                             { "system", "light", "dark" },
                                             "system");
            group.append (make_row (_("主题"), _("决定界面与配色方案的亮暗"), mode_combo));

            /* 首选浅色 scheme */
            var light_combo = build_scheme_combo ("light-scheme");
            group.append (make_row (_("浅色配色方案"), _("留空使用默认（Adwaita）"), light_combo));

            /* 首选深色 scheme */
            var dark_combo = build_scheme_combo ("dark-scheme");
            group.append (make_row (_("深色配色方案"), _("留空使用默认（Adwaita-dark）"), dark_combo));

            return group;
        }

        /**
         * 构建 GtkSourceView 配色方案下拉框（含“默认”项）。
         * 方案 ID 直接写入 GSettings；无效 ID 会被 HighlightController 回落。
         */
        private Gtk.Widget build_scheme_combo (string key) {
            var ids = new GLib.List<string> ();
            var labels = new GLib.List<string> ();
            ids.append ("");
            labels.append (_("默认"));
            var manager = GtkSource.StyleSchemeManager.get_default ();
            var scheme_ids = manager.get_scheme_ids ();
            if (scheme_ids != null) {
                foreach (var id in scheme_ids) {
                    var scheme = manager.get_scheme (id);
                    var name = scheme != null ? scheme.get_name () : id;
                    ids.append (id);
                    labels.append (name);
                }
            }
            var current = settings.get_string (key);
            if (current == null || current == "" || ids.find (current) == null) {
                current = "";
            }
            return build_id_combo (key, list_to_array (labels), list_to_array (ids), current);
        }

        /**
         * 构建“ID ↔ 显示名”下拉框（Gtk.DropDown），并双向绑定到 GSettings 字符串键。
         * 选中变化写回 ID；设置变化时同步选中项。
         */
        private Gtk.DropDown build_id_combo (string key, string[] labels, string[] ids,
                                             string? initial) {
            var strings = new Gtk.StringList (labels);
            var dropdown = new Gtk.DropDown (strings, null);
            dropdown.valign = Gtk.Align.CENTER;
            int initial_index = 0;
            if (initial != null) {
                for (int i = 0; i < ids.length; i++) {
                    if (ids[i] == initial) {
                        initial_index = i;
                        break;
                    }
                }
            }
            dropdown.selected = (uint) initial_index;

            dropdown.notify["selected"].connect (() => {
                var idx = (int) dropdown.selected;
                // 模型为空/失效时 -1 表示无选择。
                if (idx < 0 || idx >= ids.length) {
                    return;
                }
                var value = ids[idx];
                if (value != settings.get_string (key)) {
                    settings.set_string (key, value);
                }
            });

            // 设置被外部修改（其他窗口）时同步选中项。
            settings.changed[key].connect (() => {
                var value = settings.get_string (key);
                for (int i = 0; i < ids.length; i++) {
                    if (ids[i] == value) {
                        if ((int) dropdown.selected != i) {
                            dropdown.selected = (uint) i;
                        }
                        return;
                    }
                }
            });

            return dropdown;
        }

        /* ------------------------------------------------------- 新建文档 */

        private Gtk.Widget build_new_document_group () {
            var group = make_group (_("新建文档"));

            /* 默认编码 */
            var enc_ids = new GLib.List<string> ();
            var enc_labels = new GLib.List<string> ();
            var seen = new GLib.HashTable<string, bool> (str_hash, str_equal);
            foreach (var enc in EncodingTable.common_encodings ()) {
                if (seen.contains (enc.up ())) {
                    continue;
                }
                seen.insert (enc.up (), true);
                enc_ids.append (enc);
                enc_labels.append (EncodingTable.display_name (enc));
            }
            var current_enc = settings.get_string ("default-encoding");
            if (enc_ids.find (current_enc) == null) {
                enc_ids.append (current_enc);
                enc_labels.append (EncodingTable.display_name (current_enc));
            }
            var encoding_combo = build_id_combo ("default-encoding", list_to_array (enc_labels),
                                                 list_to_array (enc_ids), current_enc);
            group.append (make_row (_("默认编码"), null, encoding_combo));

            /* 默认换行 */
            var current_nl = settings.get_string ("default-newline");
            if (current_nl != "lf" && current_nl != "crlf" && current_nl != "cr") {
                current_nl = Platform.default_newline;
            }
            var newline_combo = build_id_combo ("default-newline",
                                                { "Unix (LF)", "Windows (CRLF)", "Classic Mac (CR)" },
                                                { "lf", "crlf", "cr" },
                                                current_nl);
            group.append (make_row (_("默认换行符"), null, newline_combo));

            /* 默认 BOM */
            group.append (make_switch_row ("default-bom", _("新建时写入 BOM"),
                                           _("仅在所选编码支持 BOM 时生效")));

            return group;
        }

        /* ------------------------------------------------------- 小部件 */

        /** GLib.List<string> → string[]（保持顺序）。 */
        private static string[] list_to_array (GLib.List<string> list) {
            var result = new string[list.length ()];
            int i = 0;
            foreach (var item in list) {
                result[i++] = item;
            }
            return result;
        }

        private Gtk.Box make_group (string title) {
            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);
            box.add_css_class ("card");

            var heading = new Gtk.Label (title);
            heading.xalign = 0.0f;
            heading.add_css_class ("heading");
            heading.margin_top = heading.margin_bottom = 8;
            heading.margin_start = heading.margin_end = 12;

            var outer = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            outer.append (heading);
            outer.append (box);
            return box;
        }

        private Gtk.Widget make_row (string title, string? subtitle, Gtk.Widget control) {
            var row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 12);
            row.margin_top = row.margin_bottom = 8;
            row.margin_start = row.margin_end = 12;
            row.add_css_class ("texte-settings-row");

            var text_box = new Gtk.Box (Gtk.Orientation.VERTICAL, 2);
            text_box.hexpand = true;
            var label = new Gtk.Label (title);
            label.xalign = 0.0f;
            text_box.append (label);
            if (subtitle != null) {
                var sub = new Gtk.Label (subtitle);
                sub.xalign = 0.0f;
                sub.wrap = true;
                sub.add_css_class ("dim-label");
                sub.add_css_class ("caption");
                text_box.append (sub);
            }
            row.append (text_box);

            control.valign = Gtk.Align.CENTER;
            row.append (control);
            return row;
        }

        /**
         * 绑定布尔键到开关行；点击整行也可切换。
         * @param key GSettings 布尔键名
         * @param title 行标题
         * @param subtitle 可选说明
         */
        private Gtk.Widget make_switch_row (string key, string title, string? subtitle) {
            var state = new Gtk.Switch ();
            state.valign = Gtk.Align.CENTER;
            settings.bind (key, state, "active", GLib.SettingsBindFlags.DEFAULT);

            var row = make_row (title, subtitle, state);
            row.add_css_class ("texte-settings-switchrow");
            return row;
        }
    }
}
