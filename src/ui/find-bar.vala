/* find-bar.vala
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
     * 顶部非模态查找/替换条（SPEC FR-8）。
     *
     * 【实现说明】PLAN §3.13 以 `FindBar : Gtk.SearchBar` 建模；但 GTK 4.24 的头文件中
     * GtkSearchBar 为不完全类型（`typedef struct _GtkSearchBar GtkSearchBar;`），
     * Vala 无法据此生成子类结构体（编译期 "parent_instance 类型不完全"）。
     * 因此这里采用组合：本类持有内部 Gtk.SearchBar，通过 [CCode (cname = "GtkSearchBar")]
     * 暴露出的 widget 交给 Page 挂到布局中。公开方法/信号与契约完全一致。
     *
     * - Ctrl+F 打开查找；Ctrl+H 同时展开替换行；
     * - 使用 GtkSource.SearchContext 搜索，命中项由 GSV 自动高亮；
     * - 默认循环查找，可切换区分大小写与正则；Esc 关闭并清除高亮；
     * - 全部替换在单次用户操作内完成，保证一次撤销可回退。
     */
    public class FindBar : GLib.Object {
        /** 创建 Gtk.SearchBar 并立即 ref_sink，使本对象成为其正式所有者。 */
        private static Gtk.SearchBar create_search_bar () {
            var bar = new Gtk.SearchBar ();
            // Gtk.SearchBar 为 GInitiallyUnowned：浮引用必须先 sink，
            // 否则过早交给容器/属性时其子控件会被提前释放（运行期崩溃）。
            unowned GLib.Object obj = bar;
            obj.ref_sink ();
            return bar;
        }

        private Gtk.SearchBar? _search_bar = null;

        /** 内部访问器：search_bar 在构造中创建，之后恒非空。 */
        private Gtk.SearchBar search_bar {
            get { return (!) _search_bar; }
            set { _search_bar = value; }
        }
        private Gtk.SearchEntry search_entry;
        private Gtk.Entry replace_entry;
        private Gtk.Label result_label;
        private Gtk.Revealer replace_revealer;
        private Gtk.ToggleButton case_button;
        private Gtk.ToggleButton regex_button;
        private Gtk.Label search_error_label;
        private Gtk.Revealer search_error_revealer;

        private Gtk.TextView? view;
        private GtkSource.Buffer? buffer;
        private GtkSource.SearchSettings search_settings;
        private GtkSource.SearchContext? search_context;
        private ulong buffer_changed_handler = 0;

        /** 查找条已关闭。 */
        public signal void closed ();

        /** 供 Page 加入布局的控件（Gtk.SearchBar，随 search_mode_enabled 显隐）。 */
        public Gtk.Widget widget {
            owned get { return search_bar; }
        }

        /** 查找条当前是否可见（与 Gtk.SearchBar.search-mode-enabled 同义）。 */
        public bool active { get { return search_bar.search_mode_enabled; } }

        public FindBar () {
            search_settings = new GtkSource.SearchSettings ();
            search_settings.wrap_around = true;
            search_settings.case_sensitive = false;
            search_settings.regex_enabled = false;

            search_bar = create_search_bar ();
            search_bar.show_close_button = true;
            search_bar.add_css_class ("texte-findbar");
            search_bar.set_search_mode (false);
            // 内容外层是普通 Gtk.Box（SearchEntry 为原生窗口，不能直接作为 child）。
            search_bar.child = build_content ();

            search_bar.notify["search-mode-enabled"].connect (() => {
                if (!search_bar.search_mode_enabled) {
                    stop_search ();
                }
            });
        }

        ~FindBar () {
            detach_buffer ();
        }

        private Gtk.Widget build_content () {
            // Gtk.SearchBar 的 "child" 属性要求“非原生”控件；而 Gtk.SearchEntry
            // 是原生窗口（popover 需要），直接作为 SearchBar.child 会被拒绝。
            // 因此全部内容放在一个普通 Gtk.Box 中，再作为 SearchBar.child。
            var content = new Gtk.Box (Gtk.Orientation.VERTICAL, 0);

            var outer = new Gtk.Box (Gtk.Orientation.VERTICAL, 6);
            outer.margin_start = outer.margin_end = 8;
            outer.margin_top = outer.margin_bottom = 6;

            /* -------- 第一行：查找 -------- */
            var find_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);

            search_entry = new Gtk.SearchEntry ();
            search_entry.placeholder_text = _("查找");
            search_entry.hexpand = true;
            search_entry.search_changed.connect (on_search_changed);
            search_entry.activate.connect (find_next);
            search_entry.next_match.connect (find_next);
            search_entry.previous_match.connect (find_previous);
            search_entry.stop_search.connect (() => {
                search_bar.search_mode_enabled = false;
            });
            find_row.append (search_entry);
            search_bar.connect_entry (search_entry);

            result_label = new Gtk.Label ("");
            result_label.add_css_class ("dim-label");
            result_label.add_css_class ("caption");
            result_label.xalign = 0.0f;
            find_row.append (result_label);

            case_button = new Gtk.ToggleButton ();
            case_button.icon_name = "format-text-direction-ltr-symbolic";
            case_button.label = "Aa";
            case_button.tooltip_text = _("区分大小写");
            case_button.toggled.connect (() => {
                search_settings.case_sensitive = case_button.active;
                on_search_changed ();
            });
            find_row.append (case_button);

            regex_button = new Gtk.ToggleButton ();
            regex_button.label = ".*";
            regex_button.tooltip_text = _("使用正则表达式");
            regex_button.toggled.connect (() => {
                search_settings.regex_enabled = regex_button.active;
                on_search_changed ();
            });
            find_row.append (regex_button);

            var prev_button = new Gtk.Button ();
            prev_button.child = new Gtk.Image.from_icon_name ("go-up-symbolic");
            prev_button.tooltip_text = _("上一个匹配（Shift+Enter）");
            prev_button.add_css_class ("flat");
            prev_button.clicked.connect (() => {
                find_previous ();
            });
            find_row.append (prev_button);

            var next_button = new Gtk.Button ();
            next_button.child = new Gtk.Image.from_icon_name ("go-down-symbolic");
            next_button.tooltip_text = _("下一个匹配（Enter）");
            next_button.add_css_class ("flat");
            next_button.clicked.connect (() => {
                find_next ();
            });
            find_row.append (next_button);

            outer.append (find_row);

            /* -------- 正则错误提示 -------- */
            search_error_label = new Gtk.Label ("");
            search_error_label.xalign = 0.0f;
            search_error_label.add_css_class ("error");
            search_error_label.add_css_class ("caption");
            search_error_revealer = new Gtk.Revealer ();
            search_error_revealer.child = search_error_label;
            search_error_revealer.reveal_child = false;
            outer.append (search_error_revealer);

            /* -------- 第二行：替换（可折叠） -------- */
            var replace_row = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);

            replace_entry = new Gtk.Entry ();
            replace_entry.placeholder_text = _("替换为");
            replace_entry.hexpand = true;
            replace_entry.activate.connect (replace_current);
            replace_row.append (replace_entry);

            var replace_button = new Gtk.Button.with_label (_("替换"));
            replace_button.tooltip_text = _("替换当前匹配项");
            replace_button.clicked.connect (replace_current);
            replace_row.append (replace_button);

            var replace_all_button = new Gtk.Button.with_label (_("全部替换"));
            replace_all_button.tooltip_text = _("替换全部匹配项");
            replace_all_button.clicked.connect (replace_all);
            replace_row.append (replace_all_button);

            replace_revealer = new Gtk.Revealer ();
            replace_revealer.child = replace_row;
            replace_revealer.reveal_child = false;
            replace_revealer.transition_type = Gtk.RevealerTransitionType.SLIDE_DOWN;
            outer.append (replace_revealer);

            content.append (outer);
            return content;
        }

        /* ----------------------------------------------------------- 挂接 */

        /**
         * 绑定到视图（传 GtkSource.View）。重复调用会先解绑旧缓冲区（标签切换）。
         */
        public void attach (Gtk.TextView view) {
            detach_buffer ();
            this.view = view;
            this.buffer = (GtkSource.Buffer) view.buffer;

            buffer_changed_handler = buffer.changed.connect (() => {
                if (search_bar.search_mode_enabled) {
                    update_occurrences ();
                }
            });
            search_context = new GtkSource.SearchContext (buffer, search_settings);
            search_context.highlight = true;
        }

        private void detach_buffer () {
            if (buffer != null && buffer_changed_handler != 0) {
                buffer.disconnect (buffer_changed_handler);
            }
            buffer_changed_handler = 0;
            search_context = null;
            buffer = null;
            view = null;
        }

        /** 打开查找条并聚焦查找框。 */
        public void present_find () {
            replace_revealer.reveal_child = false;
            search_bar.search_mode_enabled = true;
            search_entry.grab_focus ();
            search_entry.select_region (0, -1);
            on_search_changed ();
        }

        /** 打开查找条并展开替换行（Ctrl+H）。 */
        public void present_replace () {
            replace_revealer.reveal_child = true;
            search_bar.search_mode_enabled = true;
            search_entry.grab_focus ();
            search_entry.select_region (0, -1);
            on_search_changed ();
        }

        /** 关闭查找条并回到编辑区。 */
        public void close () {
            search_bar.search_mode_enabled = false;
        }

        /** Esc / 关闭按钮：隐藏查找条、清除匹配高亮、回到编辑区。 */
        private void stop_search () {
            search_bar.search_mode_enabled = false;
            if (search_context != null) {
                search_context.highlight = false;
            }
            result_label.label = "";
            search_error_revealer.reveal_child = false;
            if (view != null) {
                view.grab_focus ();
            }
            closed ();
        }

        /* ----------------------------------------------------------- 搜索 */

        private void on_search_changed () {
            var text = search_entry.text;
            if (text == "") {
                search_settings.search_text = null;
                result_label.label = "";
                search_error_revealer.reveal_child = false;
                return;
            }
            search_settings.search_text = text;
            if (search_context == null && view != null) {
                attach (view);
            }
            check_regex_error ();
            update_occurrences ();
        }

        private bool check_regex_error () {
            if (search_context == null || !regex_button.active) {
                search_error_revealer.reveal_child = false;
                return false;
            }
            var error = search_context.regex_error;
            if (error != null) {
                search_error_label.label = _("正则表达式错误：%s").printf (error.message);
                search_error_revealer.reveal_child = true;
                return true;
            }
            search_error_revealer.reveal_child = false;
            return false;
        }

        private void update_occurrences () {
            if (search_context == null || search_settings.search_text == null) {
                result_label.label = "";
                return;
            }
            var count = search_context.occurrences_count;
            if (count < 0) {
                result_label.label = "";
            } else if (count == 0) {
                result_label.label = _("无匹配");
                result_label.add_css_class ("error");
            } else {
                result_label.remove_css_class ("error");
                result_label.label = _("%d 个匹配").printf (count);
            }
        }

        private bool has_search_text () {
            if (search_context == null) {
                return false;
            }
            var text = search_settings.search_text;
            return text != null && text != "";
        }

        /** 向前（文档顺序）查找一个匹配并选中；循环查找。 */
        public void find_next () {
            if (!has_search_text () || check_regex_error ()) {
                return;
            }
            Gtk.TextIter start;
            Gtk.TextIter end;
            if (buffer.get_selection_bounds (out start, out end)) {
                // 从选区末尾继续，避免重复命中当前项。
                start = end;
            } else {
                buffer.get_iter_at_mark (out start, buffer.get_insert ());
            }
            Gtk.TextIter match_start;
            Gtk.TextIter match_end;
            bool wrapped;
            if (search_context.forward (start, out match_start, out match_end, out wrapped)) {
                select_match (match_start, match_end);
            } else {
                result_label.label = _("无匹配");
                result_label.add_css_class ("error");
            }
        }

        /** 向后查找一个匹配并选中；循环查找。 */
        public void find_previous () {
            if (!has_search_text () || check_regex_error ()) {
                return;
            }
            Gtk.TextIter start;
            Gtk.TextIter end;
            if (!buffer.get_selection_bounds (out start, out end)) {
                buffer.get_iter_at_mark (out start, buffer.get_insert ());
            }
            Gtk.TextIter match_start;
            Gtk.TextIter match_end;
            bool wrapped;
            if (search_context.backward (start, out match_start, out match_end, out wrapped)) {
                select_match (match_start, match_end);
            } else {
                result_label.label = _("无匹配");
                result_label.add_css_class ("error");
            }
        }

        private void select_match (Gtk.TextIter match_start, Gtk.TextIter match_end) {
            buffer.select_range (match_start, match_end);
            if (view != null) {
                view.scroll_mark_onscreen (buffer.get_insert ());
            }
            var pos = search_context.get_occurrence_position (match_start, match_end);
            var total = search_context.occurrences_count;
            if (pos > 0 && total > 0) {
                result_label.remove_css_class ("error");
                result_label.label = _("第 %d 个，共 %d 个").printf (pos, total);
            }
        }

        /** 替换当前匹配；若无选中匹配则先查找下一个。 */
        public void replace_current () {
            if (!has_search_text () || check_regex_error ()) {
                return;
            }
            Gtk.TextIter start;
            Gtk.TextIter end;
            if (!buffer.get_selection_bounds (out start, out end)) {
                find_next ();
                return;
            }
            // 仅当当前选区确实是匹配项时才替换，避免误删用户选区。
            Gtk.TextIter match_start;
            Gtk.TextIter match_end;
            bool wrapped;
            if (!search_context.forward (start, out match_start, out match_end, out wrapped)) {
                return;
            }
            if (match_start.compare (start) != 0 || match_end.compare (end) != 0) {
                return;
            }
            var replacement = replace_entry.text;
            try {
                search_context.replace (start, end, replacement, replacement.length);
            } catch (GLib.Error e) {
                report_error (_("替换失败"), _("无法完成替换。"));
                return;
            }
            update_occurrences ();
            find_next ();
        }

        /**
         * 全部替换：在单次用户操作中完成，保证一次撤销即可回退（AC-8.2）。
         */
        public void replace_all () {
            if (!has_search_text () || check_regex_error ()) {
                return;
            }
            var replacement = replace_entry.text;
            uint replaced = 0;
            buffer.begin_user_action ();
            try {
                replaced = search_context.replace_all (replacement, replacement.length);
            } catch (GLib.Error e) {
                buffer.end_user_action ();
                report_error (_("替换失败"), _("无法完成替换。"));
                return;
            }
            buffer.end_user_action ();
            result_label.remove_css_class ("error");
            result_label.label = _("已替换 %u 处").printf (replaced);
        }

        /** 以非阻塞提示报告错误（对话框异步，失败不影响编辑）。 */
        private void report_error (string title, string message) {
            Gtk.Window? parent = null;
            if (view != null) {
                parent = view.get_root () as Gtk.Window;
            }
            TextE.Dialogs.error_with_title.begin (parent, title, message);
        }
    }
}
