/* page.vala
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
     * 单个编辑页（标签页内容）：查找条 + 编辑器视图 + 状态栏。
     *
     * 职责边界（PLAN §2）：Page 只做“视图 + 编排”——
     * 文件读取/编码/二进制/保存全部委托 WP-1；语言/配色/降级委托 WP-2；
     * 本层不解析文件字节，也不修改 buffer 的语言/scheme。
     *
     * 打开时序严格按 PLAN §3.22：
     *   probe_and_read → 对话框分支 → read_confirmed → Document.apply_load
     *   → HighlightController.refresh_language → update_for_size → apply_scheme
     *   → StatusBar.bind
     */
    public class Page : Gtk.Box {
        private const string UNTITLED = "未命名";

        private TextE.FileLoader loader;
        private TextE.FileSaver saver;
        private GLib.Settings settings;

        // 公开只读属性（契约：PLAN §3.18）。
        public TextE.Document document { get; private set; }
        public GtkSource.View source_view { get; private set; }
        public TextE.HighlightController highlight { get; private set; }
        public TextE.StatusBar status_bar { get; private set; }

        /** 未命名标签序号名（如“未命名 2”）；有文件路径时忽略。 */
        public string? untitled_name { get; set; }

        private TextE.FindBar find_bar;

        private bool opening = false;
        private bool saving = false;
        private bool modified_dispatched = false;
        private bool modified_state = false;
        private bool performance_degraded = false;
        private string? open_error = null;
        private int zoom_level = 0;
        private Gtk.CssProvider? font_provider = null;
        private Gtk.CssProvider? view_provider = null;
        private Gtk.Popover? popup = null;

        /** 标题变化（文件名、未命名序号或修改标记变化）。 */
        public signal void title_changed ();
        /** 修改状态变化。 */
        public signal void modified_changed ();

        /**
         * @param doc 文档（持有 GtkSource.Buffer）
         * @param loader 自建文件加载器（WP-1）
         * @param saver 自建文件保存器（WP-1）
         * @param settings 应用设置（GSettings org.texte.TextE）
         */
        public Page (TextE.Document doc, TextE.FileLoader loader,
                     TextE.FileSaver saver, GLib.Settings settings) {
            Object (orientation: Gtk.Orientation.VERTICAL, spacing: 0);
            this.document = doc;
            this.loader = loader;
            this.saver = saver;
            this.settings = settings;

            add_css_class ("texte-page");

            // 视图与高亮由 WP-2 创建/托管。
            source_view = SourceViewFactory.create (document, settings);
            highlight = new TextE.HighlightController (source_view, document, settings);

            find_bar = new TextE.FindBar ();
            var bar_widget = find_bar.widget;
            if (bar_widget.parent == null) {
                append (bar_widget);
            }

            var scrolled = new Gtk.ScrolledWindow ();
            scrolled.vexpand = true;
            scrolled.hexpand = true;
            scrolled.child = source_view;
            append (scrolled);

            status_bar = new TextE.StatusBar ();
            append (status_bar);

            connect_signals ();
            refresh_font ();
        }

        /* -------------------------------------------------------- 属性 */

        /** 文档标题：文件名或“未命名 N”（由 Window 在创建时设定）。 */
        public string title {
            owned get {
                if (document.file != null) {
                    return document.file.get_basename ();
                }
                if (untitled_name != null) {
                    return untitled_name;
                }
                return _(UNTITLED);
            }
        }

        /** 是否有未保存修改（以缓冲区修改标记为准）。 */
        public bool has_unsaved_changes { get { return document.buffer.get_modified (); } }

        /** 最近一次打开流程的错误描述（供 Window 提示；null 表示无错误）。 */
        public string? last_open_error { get { return open_error; } }

        /** 所属顶层窗口（对话框的父窗口）；不在窗口内时返回 null。 */
        private Gtk.Window? parent_window {
            get { return get_root () as Gtk.Window; }
        }

        /* ------------------------------------------------------ 信号连接 */

        private void connect_signals () {
            // 修改标记：buffer.modified 变化 → 通知 Window 更新标签/标题。
            unowned var buffer = document.buffer;
            buffer.notify["modified"].connect (() => {
                dispatch_modified ();
            });

            // 高亮因性能被关闭 → 状态栏提示。
            highlight.highlight_disabled_for_performance.connect (() => {
                performance_degraded = true;
                status_bar.set_highlight_off_hint (true);
            });
            highlight.language_changed.connect (() => {
                // 语言变化只影响着色，无需额外动作。
            });

            // 设置变化：高亮总开关（性能降级期间保持关闭，不由设置强行打开）。
            settings.changed["highlight-enabled"].connect (() => {
                if (!performance_degraded) {
                    highlight.enabled = settings.get_boolean ("highlight-enabled");
                    status_bar.set_highlight_off_hint (!highlight.enabled);
                }
            });
            settings.changed["wrap-lines"].connect (() => {
                source_view.wrap_mode = settings.get_boolean ("wrap-lines")
                    ? Gtk.WrapMode.WORD_CHAR : Gtk.WrapMode.NONE;
            });
            settings.changed["show-line-numbers"].connect (() => {
                source_view.show_line_numbers = settings.get_boolean ("show-line-numbers");
            });
            settings.changed["tab-width"].connect (() => {
                source_view.tab_width = settings.get_uint ("tab-width");
            });
            settings.changed["font-family"].connect (refresh_font);
            settings.changed["font-size"].connect (refresh_font);

            find_bar.closed.connect (() => {
                focus_editor ();
            });

            // 页面首次显示后把查找条挂到当前缓冲区。
            map.connect (() => {
                find_bar.attach (source_view);
            });

            status_bar.encoding_clicked.connect (() => {
                show_encoding_popover ();
            });
            status_bar.newline_clicked.connect (() => {
                show_newline_popover ();
            });
        }

        private void dispatch_modified () {
            var current = has_unsaved_changes;
            if (current == modified_state && modified_dispatched) {
                return;
            }
            modified_dispatched = true;
            modified_state = current;
            modified_changed ();
            title_changed ();
        }

        /* ------------------------------------------------------ 打开文件 */

        /**
         * 打开文件并编排后续处理（PLAN §3.22）。
         *
         * 打开失败（二进制/过大/取消/编码未选）时不改动当前缓冲区内容。
         */
        public async void open (GLib.File file) {
            if (opening) {
                return;
            }
            opening = true;
            open_error = null;

            // WP-1 契约声明 probe_and_read 不抛异常（以 outcome 表达失败）。
            TextE.LoadResult result = yield loader.probe_and_read (file, null, null);
            bool handled = false;
            bool proceed = false;

            switch (result.outcome) {
            case LoadOutcome.SUCCESS:
                proceed = true;
                break;
            case LoadOutcome.BINARY_REJECTED:
                yield Dialogs.binary_rejected (parent_window, file.get_basename ());
                break;
            case LoadOutcome.FILE_TOO_LARGE: {
                var mib = (double) result.file_size / (1024.0 * 1024.0);
                open_error = _("文件“%s”过大（约 %.1f MiB），为保护性能不予打开。")
                    .printf (file.get_basename (), mib);
                yield Dialogs.error_with_title (parent_window, _("无法打开"), open_error);
                break;
            }
            case LoadOutcome.NEED_CONFIRM: {
                bool ok = yield Dialogs.confirm_large_file (parent_window, result.file_size);
                if (!ok) {
                    break;
                }
                result = yield read_confirmed (
                    file, null, _("无法读取文件“%s”").printf (file.get_basename ()), out handled);
                if (handled) {
                    open_error = result.detail;
                    yield Dialogs.error_with_title (parent_window, _("打开失败"), open_error);
                    break;
                }
                proceed = (result.outcome == LoadOutcome.SUCCESS);
                if (!proceed && result.outcome == LoadOutcome.BINARY_REJECTED) {
                    yield Dialogs.binary_rejected (parent_window, file.get_basename ());
                } else if (!proceed && result.outcome == LoadOutcome.ERROR) {
                    open_error = result.detail ?? _("未知错误");
                    yield Dialogs.error_with_title (parent_window, _("打开失败"), open_error);
                }
                break;
            }
            case LoadOutcome.ENCODING_UNDETECTED: {
                uint8[] head = yield read_head_guarded (file, out handled);
                if (handled) {
                    break;
                }
                var detector = new EncodingDetector (settings.get_boolean ("use-uchardet"));
                var dialog = new EncodingDialog (parent_window, detector, head, null);
                string? chosen = yield dialog.choose ();
                if (chosen == null) {
                    break;
                }
                result = yield read_confirmed (
                    file, chosen, _("无法读取文件“%s”").printf (file.get_basename ()), out handled);
                if (handled) {
                    open_error = result.detail;
                    yield Dialogs.error_with_title (parent_window, _("打开失败"), open_error);
                    break;
                }
                proceed = (result.outcome == LoadOutcome.SUCCESS);
                if (!proceed) {
                    open_error = result.detail ?? _("该编码无法解码文件内容。");
                    yield Dialogs.error_with_title (parent_window, _("打开失败"), open_error);
                }
                break;
            }
            case LoadOutcome.ERROR:
                open_error = result.detail ?? _("无法读取文件“%s”。").printf (file.get_basename ());
                yield Dialogs.error_with_title (parent_window, _("打开失败"), open_error);
                break;
            default:
                break;
            }

            if (!proceed) {
                opening = false;
                return;
            }

            apply_load (file, result);
            opening = false;
        }

        /**
         * 把加载结果写入文档并完成高亮/状态栏编排（PLAN §3.22 后半段）。
         */
        private void apply_load (GLib.File file, TextE.LoadResult result) {
            performance_degraded = false;

            // 文档写入缓冲区与元数据（WP-1 唯一真相）。
            document.apply_load (result);
            document.set_file (file);
            document.set_externally_modified (false);

            // 语言识别输入：文件名 + content-type + 首行（shebang）。
            var first_line = read_first_line (result.text);

            // 1) 语言 → 2) 大文件降级 → 3) 配色（顺序与 PLAN §3.22 一致）。
            highlight.refresh_language (file.get_basename (), result.content_type, first_line);

            int line_count = count_lines (result.text);
            int max_line_length = measure_max_line_length (result.text);
            highlight.update_for_size (result.file_size, max_line_length, line_count);

            // 降级判定：高亮已关闭，或触及任一性能阈值。
            performance_degraded = !highlight.enabled
                || line_count > document.limits.max_line_count
                || max_line_length > document.limits.max_line_length
                || result.file_size > FileLimits.HIGHLIGHT_MAX_BYTES;
            highlight.apply_scheme ();
            status_bar.set_highlight_off_hint (performance_degraded);

            // 绑定状态栏并复位修改标记（加载后的缓冲区必须以“未修改”呈现）。
            status_bar.bind (document, source_view);
            document.buffer.set_modified (false);
            modified_state = false;
            modified_dispatched = true;

            // 光标回到文件开头。
            Gtk.TextIter start;
            document.buffer.get_start_iter (out start);
            document.buffer.place_cursor (start);

            focus_editor ();
            title_changed ();
            modified_changed ();
        }

        /**
         * 调用 FileLoader.read_confirmed 并统一收口错误信息。
         * @param prefix 出错时的提示前缀（中文，含文件名）
         * @param error_handled 输出：是否发生异常（此时 detail 为可读中文）
         */
        private async TextE.LoadResult read_confirmed (GLib.File file, string? chosen,
                                                       string prefix, out bool error_handled) {
            error_handled = false;
            // 先以 probe_and_read 的 forced_encoding 完成“编码 → 换行/BOM/content-type”探测，
            // 再用 read_confirmed 按该编码读取全文；两者任一失败都以可读中文收口。
            TextE.LoadResult result = yield loader.read_confirmed (file, chosen, null);
            if (result.outcome == LoadOutcome.ERROR && result.detail == null) {
                result.detail = "%s：%s".printf (prefix, _("未知错误"));
            }
            return result;
        }

        /**
         * 读取文件采样头（≤ ENCODING_SAMPLE_BYTES）并显示可读错误。
         * @param error_handled 输出：是否发生异常（异常时已弹出对话框）
         */
        private async uint8[] read_head_guarded (GLib.File file, out bool error_handled) {
            error_handled = false;
            try {
                return yield read_head (file);
            } catch (GLib.Error e) {
                error_handled = true;
                open_error = _("无法读取文件“%s”：%s").printf (file.get_basename (),
                                                              readable_error (e));
                yield Dialogs.error_with_title (parent_window, _("打开失败"), open_error);
                return new uint8[0];
            }
        }

        /**
         * 读取文件采样头（≤ ENCODING_SAMPLE_BYTES）用于编码选择对话框预览。
         * 只读前 N 字节，不读取整个文件（PLAN §3.6）。
         */
        private static async uint8[] read_head (GLib.File file) throws GLib.Error {
            var stream = yield file.read_async (GLib.Priority.DEFAULT, null);
            GLib.Bytes data = new GLib.Bytes (null);
            try {
                data = yield stream.read_bytes_async (FileLimits.ENCODING_SAMPLE_BYTES,
                                                      GLib.Priority.DEFAULT, null);
            } finally {
                try {
                    yield stream.close_async (GLib.Priority.DEFAULT, null);
                } catch (GLib.Error e) {
                    // 关闭失败不影响已读取的采样头。
                }
            }
            return data.get_data ();
        }

        /** 取首行（长度有界），供语言识别查看 shebang。 */
        private static string? read_first_line (string text) {
            if (text == "") {
                return null;
            }
            int nl = text.index_of_char ('\n');
            string line = nl >= 0 ? text.substring (0, nl) : text;
            if (line.length > 256) {
                line = line.substring (0, 256);
            }
            return line;
        }

        private static int count_lines (string text) {
            int count = 1;
            for (int i = 0; i < text.length; i++) {
                if (text[i] == '\n') {
                    count++;
                }
            }
            return count;
        }

        private static int measure_max_line_length (string text) {
            int max_len = 0;
            int current = 0;
            for (int i = 0; i < text.length; i++) {
                if (text[i] == '\n') {
                    if (current > max_len) {
                        max_len = current;
                    }
                    current = 0;
                } else {
                    current++;
                }
            }
            if (current > max_len) {
                max_len = current;
            }
            return max_len;
        }

        /* ------------------------------------------------------ 保存 */

        /**
         * 保存：有路径则写回（沿用当前编码/BOM/换行）；无路径转为“另存为”。
         * @return true 表示已保存
         */
        public async bool save () {
            if (document.file == null) {
                return yield save_as ();
            }
            return yield save_to (document.file, null, null, null);
        }

        /**
         * 另存为：选路径并允许改编码/换行/BOM（SPEC FR-10）。
         * @return true 表示已保存
         */
        public async bool save_as () {
            var window = parent_window;
            var dialog = new Gtk.FileDialog ();
            dialog.title = _("另存为");
            dialog.accept_label = _("保存");
            dialog.modal = true;
            if (document.file != null) {
                dialog.initial_file = document.file;
            } else {
                dialog.initial_name = _("未命名.txt");
            }

            GLib.File? target = null;
            try {
                target = yield dialog.save (window, null);
            } catch (GLib.Error e) {
                // 用户取消不是错误。
                return false;
            }
            if (target == null) {
                return false;
            }

            // 保存选项：编码/换行/BOM（默认沿用当前值）。
            var options = yield SaveOptionsDialog.ask (window, document);
            if (options == null) {
                return false;
            }
            SaveOptions opts = (!) options;
            return yield save_to (target, opts.encoding, opts.bom, opts.newline);
        }

        private async bool save_to (GLib.File target, string? encoding, bool? bom, string? newline) {
            if (saving) {
                return false;
            }
            saving = true;
            bool ok = false;
            try {
                ok = yield saver.save_document (document, target, encoding, bom, newline, null);
            } catch (GLib.Error e) {
                yield Dialogs.error_with_title (parent_window, _("保存失败"),
                                                _("无法保存到“%s”：%s")
                                                .printf (target.get_basename (), readable_error (e)));
                saving = false;
                return false;
            }
            saving = false;
            if (ok) {
                document.set_file (target);
                document.buffer.set_modified (false);
                dispatch_modified ();
                title_changed ();
            }
            return ok;
        }

        /* ------------------------------------------------------ 编辑辅助 */

        public void focus_editor () {
            source_view.grab_focus ();
        }

        /** Ctrl+F：显示/隐藏查找条。 */
        public void toggle_find () {
            if (find_bar.active) {
                find_bar.close ();
                focus_editor ();
            } else {
                find_bar.attach (source_view);
                find_bar.present_find ();
            }
        }

        /** Ctrl+H：显示查找并展开替换。 */
        public void show_replace () {
            find_bar.attach (source_view);
            find_bar.present_replace ();
        }

        /** 缩放：delta > 0 放大，< 0 缩小，0 复位（相对设置字号的档位）。 */
        public void zoom_by (int delta) {
            if (delta == 0) {
                zoom_level = 0;
            } else {
                zoom_level += delta;
            }
            apply_zoom ();
        }

        private void apply_zoom () {
            int level = zoom_level;
            if (level < -6) {
                level = -6;
            }
            if (level > 24) {
                level = 24;
            }
            zoom_level = level;
            double base_size = settings.get_double ("font-size");
            double size = base_size + level;
            if (size < 4.0) {
                size = 4.0;
            }
            var family = settings.get_string ("font-family");
            if (family == null || family.strip () == "") {
                family = Platform.monospace_font_css;
            }

            // 以 CSS 设置字体族/字号：等宽字体族已含引号与逗号回退列表。
            // 每个 Page 持有独立 provider，互不影响。
            if (font_provider != null) {
                var css = ".texte-page .texte-custom-font text { font-family: %s; font-size: %.1fpt; }"
                    .printf (family, size);
                font_provider.load_from_data (css.data);
            }
            if (!source_view.has_css_class ("texte-custom-font")) {
                source_view.add_css_class ("texte-custom-font");
            }
            if (view_provider != null) {
                // 视图级字号：控制行号区与整体行高。
                var view_css = ".texte-custom-font { font-size: %.1fpt; }".printf (size);
                view_provider.load_from_data (view_css.data);
            }
        }

        /** 按设置刷新字体/字号（设置变化时调用）。 */
        public void refresh_font () {
            ensure_font_providers ();
            apply_zoom ();
        }

        /** 首次使用时把字体 CSS provider 注册到 display（每页各一份，互不影响）。 */
        private void ensure_font_providers () {
            var display = get_display ();
            if (display == null || font_provider != null) {
                return;
            }
            font_provider = new Gtk.CssProvider ();
            view_provider = new Gtk.CssProvider ();
            Gtk.StyleContext.add_provider_for_display (display, font_provider,
                                                       Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
            Gtk.StyleContext.add_provider_for_display (display, view_provider,
                                                       Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
        }

        /* ------------------------------------------------------ 状态栏菜单 */

        private void show_encoding_popover () {
            dismiss_popup ();

            var menu = new GLib.Menu ();
            var section = new GLib.Menu ();
            foreach (var enc in EncodingTable.common_encodings ()) {
                var item = new GLib.MenuItem (EncodingTable.display_name (enc), null);
                item.set_action_and_target_value ("win.reopen-as", new GLib.Variant.string (enc));
                section.append_item (item);
            }
            menu.append_section (null, section);

            var more = new GLib.Menu ();
            more.append (_("其他编码…"), "win.reopen-as-choose");
            menu.append_section (null, more);

            popup = new Gtk.PopoverMenu.from_model (menu);
            popup.add_css_class ("texte-status-popover");
            popup.set_parent (status_bar.encoding_button_widget);
            popup.notify["visible"].connect (() => {
                if (popup != null && !popup.visible) {
                    popup = null;
                }
            });
            popup.popup ();
        }

        private void show_newline_popover () {
            dismiss_popup ();

            var menu = new GLib.Menu ();
            menu.append ("Unix (LF)", "win.newline-set::lf");
            menu.append ("Windows (CRLF)", "win.newline-set::crlf");
            menu.append ("Classic Mac (CR)", "win.newline-set::cr");

            popup = new Gtk.PopoverMenu.from_model (menu);
            popup.add_css_class ("texte-status-popover");
            popup.set_parent (status_bar.newline_button_widget);
            popup.notify["visible"].connect (() => {
                if (popup != null && !popup.visible) {
                    popup = null;
                }
            });
            popup.popup ();
        }

        private void dismiss_popup () {
            if (popup != null) {
                popup.popdown ();
                popup = null;
            }
        }

        /**
         * 按指定编码重新打开当前文件（SPEC FR-4）。
         * 有未保存修改时先询问；编码为 null 时弹出完整编码选择对话框。
         * @return true 表示重新打开成功
         */
        public async bool reopen_with_encoding (string? encoding) {
            if (document.file == null) {
                return false;
            }
            if (has_unsaved_changes) {
                var choice = yield Dialogs.confirm_unsaved (parent_window, title);
                if (choice == Dialogs.UnsavedChoice.CANCEL) {
                    return false;
                }
                if (choice == Dialogs.UnsavedChoice.SAVE) {
                    if (!(yield save ())) {
                        return false;
                    }
                }
            }

            var file = document.file;
            string? chosen = encoding;
            if (chosen == null) {
                bool head_failed = false;
                uint8[] head = yield read_head_guarded (file, out head_failed);
                if (head_failed) {
                    return false;
                }
                var detector = new EncodingDetector (settings.get_boolean ("use-uchardet"));
                var dialog = new EncodingDialog (parent_window, detector, head, document.encoding);
                chosen = yield dialog.choose ();
                if (chosen == null) {
                    return false;
                }
            }

            // 强制指定编码：直接以 read_confirmed(编码) 重新解码全文。
            bool read_failed = false;
            TextE.LoadResult result = yield read_confirmed (
                file, chosen, _("无法读取文件“%s”").printf (file.get_basename ()), out read_failed);
            if (read_failed) {
                yield Dialogs.error_with_title (parent_window, _("打开失败"), result.detail);
                return false;
            }
            if (result.outcome != LoadOutcome.SUCCESS) {
                yield Dialogs.error_with_title (parent_window, _("打开失败"),
                                                result.detail ?? _("该编码无法解码文件内容。"));
                return false;
            }
            apply_load (file, result);
            return true;
        }

        /** 设置当前文档的换行类型（标记已修改；保存时按此写回）。 */
        public void set_newline_type (string newline_type) {
            if (document.newline_type == newline_type) {
                return;
            }
            document.set_newline_type (newline_type);
            if (!has_unsaved_changes) {
                document.buffer.set_modified (true);
                dispatch_modified ();
            }
            status_bar.set_highlight_off_hint (performance_degraded);
        }

        /* ------------------------------------------------------ 工具方法 */

        /** 将 GLib.Error 转为可读中文（避免直接展示英文内部串）。 */
        private static string readable_error (GLib.Error e) {
            if (e.domain == GLib.IOError.quark ()) {
                switch (e.code) {
                case GLib.IOError.NOT_FOUND:
                    return _("文件不存在");
                case GLib.IOError.PERMISSION_DENIED:
                    return _("没有访问权限");
                case GLib.IOError.IS_DIRECTORY:
                    return _("目标是一个目录");
                case GLib.IOError.NO_SPACE:
                    return _("磁盘空间不足");
                case GLib.IOError.NOT_SUPPORTED:
                    return _("不支持该操作");
                default:
                    return _("输入/输出错误");
                }
            }
            var msg = e.message;
            return (msg != null && msg != "") ? msg : _("未知错误");
        }
    }
}
