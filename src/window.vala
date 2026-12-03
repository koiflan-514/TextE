/* window.vala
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
     * 主窗口：Gtk.HeaderBar + 主菜单 + Gtk.Notebook 多标签（SPEC FR-13）。
     *
     * 标签页行为：
     * - 打开文件时若当前页是“干净的空标签”，直接在该页打开；否则新建标签；
     * - 关闭最后一个标签时自动补一个空白标签（与 AC-13.4 的“设置”一致：保持空白页）；
     * - 关闭有未保存修改的标签先弹“保存/不保存/取消”。
     */
    public class Window : Gtk.ApplicationWindow {
        private TextE.Application app;
        private Gtk.Notebook notebook;
        private GLib.Settings settings;
        private TextE.FileLimits limits;
        private TextE.FileLoader loader;
        private TextE.FileSaver saver;
        private TextE.EncodingDetector detector;

        private GLib.SimpleActionGroup local_actions;
        private int untitled_counter = 0;
        private bool building = false;
        private bool closing = false;
        private TextE.SettingsDialog? settings_dialog = null;
        /** 页相关动作子集是否已挂载（D5：推迟到首个标签之后）。 */
        private bool local_group_attached = false;
        /** 已挂载到窗口的动作子集（须保持在作用域内）。 */
        private GLib.GenericArray<GLib.SimpleActionGroup> attached_groups =
            new GLib.GenericArray<GLib.SimpleActionGroup> ();
        /** 暂存的待打开文件（窗口尚未就绪时由 Application 转交）。 */
        private GLib.File? pending_open_file = null;

        /**
         * 非“页相关”的窗口动作（新建标签/窗口、设置、关于、查找等）。
         * 这些动作进入组只持有单向引用，不会让窗口自持；
         * 页相关动作（save/reopen-as/newline-set/zoom…）依赖当前页，
         * 放在 build_ui() 末尾再挂载，以避开文档加载期间窗口被提前释放的时序问题（D5）。
         */
        private const string[] LOCAL_ACTIONS_STATELESS = {
            "new-tab", "new-window", "open", "close-tab", "quit",
            "find", "replace", "settings", "about", "next-tab", "prev-tab",
            "toggle-wrap", "toggle-line-numbers", "toggle-highlight"
        };

        /** 依赖当前页的动作（含字符串参数动作），在 UI 与首个标签就绪后挂载。 */
        private const string[] LOCAL_ACTIONS_PAGE = {
            "save", "save-as", "undo", "redo", "cut", "copy", "paste",
            "select-all", "zoom-in", "zoom-out", "zoom-reset", "reopen-as-choose",
            "reopen-as", "newline-set"
        };

        public Window (TextE.Application app) {
            Object (application: app, default_width: 900, default_height: 640,
                    title: _("TextE"));

            this.app = app;
            this.settings = app.settings;

            // 文件层（WP-1）与限值：按设置构造。
            limits = new TextE.FileLimits ();
            limits.soft_max_bytes = settings.get_int64 ("soft-max-bytes");
            limits.hard_max_bytes = settings.get_int64 ("hard-max-bytes");
            detector = new TextE.EncodingDetector (settings.get_boolean ("use-uchardet"));
            var binary = new TextE.BinaryDetector ();
            loader = new TextE.FileLoader (limits, detector, binary);
            saver = new TextE.FileSaver (detector);

            build_ui ();
            install_window_actions ();
            install_shortcuts ();

            settings.changed["soft-max-bytes"].connect (() => {
                limits.soft_max_bytes = settings.get_int64 ("soft-max-bytes");
            });
            settings.changed["hard-max-bytes"].connect (() => {
                limits.hard_max_bytes = settings.get_int64 ("hard-max-bytes");
            });

            new_untitled_page ();

            // 首个标签就绪后再挂载页相关动作（见 install_window_actions 注释），
            // 之后处理初始化期间由 Application 暂存的待打开文件。
            ensure_page_actions ();

            // 构造期间（Application 的 open-uri 在 create_window 返回前即转交）暂存的文件，
            // 在首标签与页相关动作就绪后立即打开——保证外部“open-uri → 立即 newline-set”生效（D5）。
            if (pending_open_file != null) {
                var file = pending_open_file;
                pending_open_file = null;
                open_file (file);
            }
        }

        /* ------------------------------------------------------------ UI */

        private void build_ui () {
            var header = new Gtk.HeaderBar ();

            var new_button = icon_button ("document-new-symbolic", _("新建标签页 (Ctrl+T)"));
            new_button.clicked.connect (() => {
                new_untitled_page ();
            });
            header.pack_start (new_button);

            var open_button = icon_button ("document-open-symbolic", _("打开 (Ctrl+O)"));
            open_button.clicked.connect (() => {
                show_open_dialog.begin ();
            });
            header.pack_start (open_button);

            var save_button = icon_button ("document-save-symbolic", _("保存 (Ctrl+S)"));
            save_button.clicked.connect (() => {
                save_current.begin ();
            });
            header.pack_start (save_button);

            var menu_button = new Gtk.MenuButton ();
            menu_button.icon_name = "open-menu-symbolic";
            menu_button.tooltip_text = _("主菜单");
            menu_button.menu_model = MenuBuilder.build_main_menu ();
            header.pack_end (menu_button);

            set_titlebar (header);

            notebook = new Gtk.Notebook ();
            notebook.vexpand = true;
            notebook.hexpand = true;
            notebook.show_border = false;
            notebook.add_css_class ("texte-notebook");
            notebook.switch_page.connect ((page, page_num) => {
                on_switch_page ();
            });
            notebook.create_window.connect ((page) => {
                // 禁止把标签拖出为独立窗口（多窗口由“新建窗口”显式提供）。
                return null;
            });
            child = notebook;

            // 文件拖放打开（text/uri-list）。
            var drop = new Gtk.DropTarget (typeof (Gdk.FileList), Gdk.DragAction.COPY);
            drop.drop.connect ((value) => {
                var files = (Gdk.FileList) value;
                if (files != null) {
                    foreach (var file in files.get_files ()) {
                        open_file (file);
                    }
                }
                return true;
            });
            // Gtk.Widget.add_controller 在 Vala 的 Gtk4 绑定中与 ShortcutManager 冲突，
            // 采用 C 侧 CCode 直接调用 gtk_widget_add_controller。
            TextE.Gtkx.widget_add_controller ((Gtk.Widget) this, (Gtk.EventController) drop);

            // 窗口关闭：确认所有未保存修改。
            close_request.connect (() => {
                if (closing) {
                    return false;
                }
                closing = true;
                confirm_close_all_async.begin ();
                return true;  // 先阻止关闭，确认后 destroy。
            });
        }

        private Gtk.Button icon_button (string icon_name, string tooltip) {
            var button = new Gtk.Button ();
            button.child = new Gtk.Image.from_icon_name (icon_name);
            button.tooltip_text = tooltip;
            button.add_css_class ("flat");
            return button;
        }

        /* ------------------------------------------------------- 动作 */

        /** 无参数窗口动作（合并无状态 + 页相关两组）。 */
        private const string[] LOCAL_ACTIONS_SIMPLE = {
            "new-tab", "new-window", "open", "save", "save-as", "close-tab", "quit",
            "undo", "redo", "cut", "copy", "paste", "select-all", "find", "replace",
            "settings", "about", "zoom-in", "zoom-out", "zoom-reset", "toggle-wrap",
            "toggle-line-numbers", "toggle-highlight", "reopen-as-choose",
            "next-tab", "prev-tab"
        };
        private const string[] LOCAL_ACTIONS_STRING = {
            "reopen-as", "newline-set"
        };

        /**
         * 创建并注册窗口本地动作组（只调用一次）。
         *
         * D5 根因与修复：Gtk.Widget 的 action group 对窗口持有“强引用”，
         * 而窗口初始化链（Window → build_ui → install_window_actions）中途
         * 挂载该组会让窗口在构造期被自持一次；在“外部 open-uri → 立即 newline-set”
         * 的时序下，Window.open_file 续体尚未运行，创建窗口的协程就被拆解，
         * 外部派发的 win.newline-set 因目标页尚未就绪而被丢弃。
         * 因此：无状态动作此时挂载（外部实例可通过 app.open-uri 唤起窗口），
         * 页相关动作推迟到 ensure_page_actions()（build_ui 末尾 + 首标签之后）。
         */
        private void install_window_actions () {
            building = true;
            local_actions = new GLib.SimpleActionGroup ();
            add_local_actions (LOCAL_ACTIONS_STATELESS);
            add_local_actions (LOCAL_ACTIONS_PAGE);
            // 组先完整注册，但只挂载“无状态”子集，避免初始化期窗口被自持。
            attach_action_subset (LOCAL_ACTIONS_STATELESS);
            building = false;

            notebook.notify["page"].connect (() => {
                update_action_states ();
            });
        }

        /**
         * 在 UI 与首个标签就绪后挂载完整动作组（含页相关动作）。
         * 若首标签尚未建立（例如构建期创建），update_action_states() 会保持其禁用态。
         */
        private void ensure_page_actions () {
            if (!local_group_attached) {
                local_group_attached = true;
                // 只追加挂载页相关动作的子集，无状态动作子集保持原样（避免重复挂载）。
                attach_action_subset (LOCAL_ACTIONS_PAGE);
            }
            update_action_states ();
        }

        /** 向窗口添加无参数动作（字符串动作单独添加，见 install_window_actions）。 */
        private void add_local_actions (string[] names) {
            var group = local_actions;
            foreach (var name in names) {
                if (is_string_action (name)) {
                    var str_action = new GLib.SimpleAction (name, new GLib.VariantType ("s"));
                    str_action.activate.connect ((param) => {
                        dispatch_local_action (name, param);
                    });
                    group.add_action (str_action);
                } else {
                    var simple_action = new GLib.SimpleAction (name, null);
                    simple_action.activate.connect (() => {
                        dispatch_local_action (name, null);
                    });
                    group.add_action (simple_action);
                }
            }
        }

        /** names 为 null 时挂载全部动作；否则仅挂载所列动作（委托到 Gtk.Widget 的动作查找）。 */
        private void attach_action_subset (string[]? names) {
            var subset = new GLib.SimpleActionGroup ();
            var subset_map = (GLib.ActionMap) subset;
            foreach (var name in LOCAL_ACTIONS_SIMPLE) {
                if (names != null && !name_in (name, names)) {
                    continue;
                }
                var action = local_actions.lookup_action (name);
                if (action != null) {
                    subset_map.add_action (action);
                }
            }
            foreach (var name in LOCAL_ACTIONS_STRING) {
                if (names != null && !name_in (name, names)) {
                    continue;
                }
                var action = local_actions.lookup_action (name);
                if (action != null) {
                    subset_map.add_action (action);
                }
            }
            TextE.Gtkx.widget_insert_action_group ((Gtk.Widget) this, "win", subset);
            attached_groups.add (subset);
        }

        private static bool is_string_action (string name) {
            return name_in (name, LOCAL_ACTIONS_STRING);
        }

        /** 判断动作名是否在给定列表内（string[] 无 contains 方法）。 */
        private static bool name_in (string name, string[] names) {
            foreach (var n in names) {
                if (n == name) {
                    return true;
                }
            }
            return false;
        }

        /** 本地动作分发（集中处理，便于统一状态更新）。 */
        private void dispatch_local_action (string name, GLib.Variant? param) {
            switch (name) {
            case "new-tab":
                new_untitled_page ();
                break;
            case "new-window":
                app.create_window ();
                break;
            case "open":
                show_open_dialog.begin ();
                break;
            case "save":
                save_current.begin ();
                break;
            case "save-as":
                save_current_as.begin ();
                break;
            case "close-tab":
                close_current_tab.begin ();
                break;
            case "quit":
                app.quit_all ();
                break;
            case "undo":
            case "redo":
            case "cut":
            case "copy":
            case "paste":
            case "select-all":
                activate_view_action (name);
                break;
            case "find":
                if (current_page != null) {
                    current_page.toggle_find ();
                }
                break;
            case "replace":
                if (current_page != null) {
                    current_page.show_replace ();
                }
                break;
            case "settings":
                show_settings ();
                break;
            case "about":
                show_about ();
                break;
            case "zoom-in":
                if (current_page != null) {
                    current_page.zoom_by (1);
                }
                break;
            case "zoom-out":
                if (current_page != null) {
                    current_page.zoom_by (-1);
                }
                break;
            case "zoom-reset":
                if (current_page != null) {
                    current_page.zoom_by (0);
                }
                break;
            case "toggle-wrap":
                settings.set_boolean ("wrap-lines", !settings.get_boolean ("wrap-lines"));
                break;
            case "toggle-line-numbers":
                settings.set_boolean ("show-line-numbers",
                                      !settings.get_boolean ("show-line-numbers"));
                break;
            case "toggle-highlight":
                settings.set_boolean ("highlight-enabled",
                                      !settings.get_boolean ("highlight-enabled"));
                break;
            case "reopen-as":
                if (param != null) {
                    reopen_as.begin (param.get_string ());
                }
                break;
            case "reopen-as-choose":
                reopen_as_choose.begin ();
                break;
            case "newline-set":
                if (param != null && current_page != null) {
                    current_page.set_newline_type (param.get_string ());
                }
                break;
            case "next-tab":
                next_tab ();
                break;
            case "prev-tab":
                prev_tab ();
                break;
            default:
                break;
            }
            update_action_states ();
        }

        /**
         * 注册快捷键：统一使用 win.* 动作名（与菜单项相同动作，避免两套实现）。
         * 作用域为 GLOBAL，使编辑区内也能触发文件/查找等操作。
         */
        private void install_shortcuts () {
            var controller = new Gtk.ShortcutController ();
            controller.scope = Gtk.ShortcutScope.GLOBAL;

            add_shortcut (controller, "<Control>t", "win.new-tab");
            add_shortcut (controller, "<Control>n", "win.new-window");
            add_shortcut (controller, "<Control>o", "win.open");
            add_shortcut (controller, "<Control>s", "win.save");
            add_shortcut (controller, "<Control><Shift>s", "win.save-as");
            add_shortcut (controller, "<Control>w", "win.close-tab");
            add_shortcut (controller, "<Control>f", "win.find");
            add_shortcut (controller, "<Control>h", "win.replace");
            add_shortcut (controller, "<Control>q", "win.quit");
            add_shortcut (controller, "<Control>plus", "win.zoom-in");
            add_shortcut (controller, "<Control>equal", "win.zoom-in");
            add_shortcut (controller, "<Control>minus", "win.zoom-out");
            add_shortcut (controller, "<Control>0", "win.zoom-reset");
            add_shortcut (controller, "<Control>Page_Down", "win.next-tab");
            add_shortcut (controller, "<Control>Page_Up", "win.prev-tab");
            add_shortcut (controller, "<Control>Tab", "win.next-tab");
            add_shortcut (controller, "<Control><Shift>Tab", "win.prev-tab");

            // Gtk.Widget.add_controller 在 Vala 绑定中不可用，经 Gtkx 调用 C API。
            TextE.Gtkx.widget_add_controller ((Gtk.Widget) this, controller);
        }

        private new void add_shortcut (Gtk.ShortcutController controller, string trigger_str,
                                   string action_name) {
            var trigger = Gtk.ShortcutTrigger.parse_string (trigger_str);
            // action(...) 为 Gtk.ShortcutAction 字符串语法（如 "action(win.save)"）。
            var action = Gtk.ShortcutAction.parse_string ("action(" + action_name + ")");
            if (trigger != null && action != null) {
                controller.add_shortcut (new Gtk.Shortcut (trigger, action));
            }
        }

        /** 按当前是否有活动页刷新依赖页面的动作可用性。 */
        private void update_action_states () {
            if (building) {
                return;
            }
            bool has_page = current_page != null;
            bool has_file = has_page && current_page.document.file != null;
            var names = new string[] { "save", "save-as", "close-tab", "undo", "redo",
                                       "cut", "copy", "paste", "select-all", "find",
                                       "replace", "zoom-in", "zoom-out", "zoom-reset" };
            foreach (var name in names) {
                set_local_enabled (name, has_page);
            }
            foreach (var name in LOCAL_ACTIONS_STRING) {
                set_local_enabled (name, has_page);
            }
            set_local_enabled ("reopen-as-choose", has_file);
        }

        private void set_local_enabled (string name, bool enabled) {
            unowned var map = local_actions;
            var action = ((GLib.ActionMap) map).lookup_action (name);
            if (action is GLib.SimpleAction) {
                ((GLib.SimpleAction) action).set_enabled (enabled);
            }
        }

        /** 主题变化后刷新高亮配色（由 Application 在 theme-mode 变化时调用）。 */
        public void refresh_theme () {
            for (int i = 0; i < notebook.get_n_pages (); i++) {
                var page = notebook.get_nth_page (i) as TextE.Page;
                if (page != null) {
                    page.highlight.apply_scheme ();
                }
            }
        }

        private void activate_view_action (string action_name) {
            var page = current_page;
            if (page == null) {
                return;
            }
            // 注：Gtk4 绑定未导出 Gtk.Widget.get_action_group()，这里通过控件内建动作
            // 的公开 API 等价执行（撤销/重做/全选用 buffer 直接实现；剪贴板交回焦点控件）。
            if (TextE.Gtkx.activate_widget_action ((Gtk.Widget) page.source_view, "view", action_name)) {
                return;
            }
            if (action_name == "select-all") {
                Gtk.TextIter start;
                Gtk.TextIter end;
                page.document.buffer.get_bounds (out start, out end);
                page.document.buffer.select_range (start, end);
                return;
            }
            if (action_name == "undo" && page.document.buffer.can_undo) {
                page.document.buffer.undo ();
                return;
            }
            if (action_name == "redo" && page.document.buffer.can_redo) {
                page.document.buffer.redo ();
                return;
            }
        }

        private async void reopen_as (string? charset) {
            var page = current_page;
            if (page == null) {
                return;
            }
            yield page.reopen_with_encoding (charset);
        }

        private async void reopen_as_choose () {
            var page = current_page;
            if (page == null) {
                return;
            }
            yield page.reopen_with_encoding (null);
        }

        /* ------------------------------------------------------- 标签 */

        public TextE.Page new_untitled_page () {
            untitled_counter++;
            var doc = new TextE.Document (limits);
            // 新建文档按设置采用默认编码/换行/BOM（默认 UTF-8、LF、无 BOM）。
            var enc = settings.get_string ("default-encoding");
            if (enc == null || enc == "") {
                enc = Platform.default_encoding;
            }
            doc.set_encoding (enc, settings.get_boolean ("default-bom"));
            var nl = settings.get_string ("default-newline");
            if (nl != "lf" && nl != "crlf" && nl != "cr") {
                nl = Platform.default_newline;
            }
            doc.set_newline_type (nl);

            var page = new TextE.Page (doc, loader, saver, settings);
            page.untitled_name = _("未命名 %d").printf (untitled_counter);
            add_page (page);
            return page;
        }

        private void add_page (TextE.Page page) {
            building = true;
            var tab = new TabLabel (page);
            // 说明：Vala 中 tab_label 为 unowned 参数，追加后由 Notebook 持有引用。
            int index = notebook.append_page (page, tab);
            var nb_page = notebook.get_page (page);
            if (nb_page != null) {
                nb_page.tab_expand = true;
                nb_page.tab_fill = true;
            }
            notebook.set_current_page (index);

            page.title_changed.connect (() => {
                update_tab_title (page, tab);
                update_window_title ();
            });
            page.modified_changed.connect (() => {
                update_tab_title (page, tab);
                update_window_title ();
            });
            page.status_bar.bind (page.document, page.source_view);
            page.refresh_font ();
            building = false;

            update_tab_title (page, tab);
            update_window_title ();
            page.focus_editor ();
        }

        private void update_tab_title (TextE.Page page, TabLabel tab) {
            tab.set_page_title (page.title, page.has_unsaved_changes);
        }

        private void update_window_title () {
            var page = current_page;
            if (page == null) {
                set_title (_("TextE"));
                return;
            }
            var modified_mark = page.has_unsaved_changes ? "*" : "";
            set_title ("%s%s — TextE".printf (modified_mark, page.title));
        }

        private void on_switch_page () {
            if (building) {
                return;
            }
            var page = current_page;
            if (page != null) {
                // 查找条与编辑区随标签切换重新挂接。
                page.focus_editor ();
            }
            update_window_title ();
        }

        /** 关闭当前标签（先确认未保存修改）。 */
        private async void close_current_tab () {
            var page = current_page;
            if (page == null) {
                return;
            }
            yield close_page (page);
        }

        private async void close_page_clicked (TextE.Page page) {
            yield close_page (page);
        }

        private async void close_page (TextE.Page page) {
            if (page.has_unsaved_changes) {
                var choice = yield Dialogs.confirm_unsaved (this, page.title);
                if (choice == Dialogs.UnsavedChoice.CANCEL) {
                    return;
                }
                if (choice == Dialogs.UnsavedChoice.SAVE) {
                    // 临时切换到该页以保证保存对话框/状态正确。
                    select_page (page);
                    bool saved = yield page.save ();
                    if (!saved) {
                        return;
                    }
                }
            }
            remove_page (page);
        }

        private void remove_page (TextE.Page page) {
            var num = notebook.page_num (page);
            if (num < 0) {
                return;
            }
            notebook.remove_page (num);
            // 保持至少一个空白标签（AC-13.4）。
            if (notebook.get_n_pages () == 0) {
                new_untitled_page ();
            }
        }

        private void select_page (TextE.Page page) {
            var num = notebook.page_num (page);
            if (num >= 0) {
                notebook.set_current_page (num);
            }
        }

        /* ------------------------------------------------------- 打开 */

        /**
         * 请求打开文件：窗口尚未完成初始化（无标签）时暂存，完成后立即打开。
         * 外部 open-uri 在窗口构造期间到达时走此路径，保证首次调用即生效（D5）。
         */
        public void request_open_file (GLib.File file) {
            if (notebook.get_n_pages () == 0) {
                pending_open_file = file;
                return;
            }
            open_file (file);
        }

        /**
         * 以新标签打开文件；若当前页是可复用的空标签则复用。
         */
        public void open_file (GLib.File file) {
            var reuse = find_reusable_page ();
            if (reuse != null) {
                select_page (reuse);
                reuse.open.begin (file, () => {
                    // 打开失败（被拒绝/取消）后，若复用页仍为空则保持可用。
                    update_window_title ();
                });
            } else {
                var doc = new TextE.Document (limits);
                var page = new TextE.Page (doc, loader, saver, settings);
                add_page (page);
                page.open.begin (file, () => {
                    update_window_title ();
                });
            }
        }

        /** 可复用页：当前显示的空且未修改、未命名标签。 */
        private TextE.Page? find_reusable_page () {
            for (int i = 0; i < notebook.get_n_pages (); i++) {
                var page = notebook.get_nth_page (i) as TextE.Page;
                if (page == null) {
                    continue;
                }
                if (page.document.file == null
                    && !page.has_unsaved_changes
                    && page.document.buffer.get_char_count () == 0) {
                    return page;
                }
            }
            return null;
        }

        private async void show_open_dialog () {
            var dialog = new Gtk.FileDialog ();
            dialog.title = _("打开文件");
            dialog.modal = true;
            dialog.accept_label = _("打开");

            try {
                var files = yield dialog.open_multiple (this, null);
                if (files == null) {
                    return;
                }
                for (uint i = 0; i < files.get_n_items (); i++) {
                    var file = files.get_item (i) as GLib.File;
                    if (file != null) {
                        open_file (file);
                    }
                }
            } catch (GLib.Error e) {
                // 用户取消不是错误。
            }
        }

        /* ------------------------------------------------------- 保存 */

        private async void save_current () {
            var page = current_page;
            if (page == null) {
                return;
            }
            yield page.save ();
        }

        private async void save_current_as () {
            var page = current_page;
            if (page == null) {
                return;
            }
            yield page.save_as ();
        }

        /* ------------------------------------------------------- 其他 */

        private void show_settings () {
            if (settings_dialog == null) {
                settings_dialog = new TextE.SettingsDialog (this, settings);
                settings_dialog.close_request.connect (() => {
                    settings_dialog = null;
                    return false;
                });
            }
            settings_dialog.present ();
        }

        private void show_about () {
            string[] authors = { "TextE contributors" };
            string[] artists = { "TextE contributors" };
            Gtk.show_about_dialog (this,
                                   "program-name", _("TextE"),
                                   "version", TextE.VERSION,
                                   "comments", _("轻量、可靠的文本编辑器"),
                                   "license-type", Gtk.License.GPL_3_0,
                                   "authors", authors,
                                   "artists", artists,
                                   "website", "https://github.com/texte/texte",
                                   "icon-name", "org.texte.TextE",
                                   "logo-icon-name", "org.texte.TextE");
        }

        /* ------------------------------------------------------- 属性 */

        /** 当前选中的页；无页时为 null。 */
        public TextE.Page? current_page {
            get {
                var num = notebook.get_current_page ();
                if (num < 0) {
                    return null;
                }
                return notebook.get_nth_page (num) as TextE.Page;
            }
        }

        /**
         * 确认关闭全部标签（窗口关闭流程，SPEC FR-10 / AC-13.2）。
         * 用户取消时返回 false。
         */
        public bool confirm_close_all () {
            // 同步入口仅用于测试/程序关闭；异步流程见 window_closing。
            for (int i = 0; i < notebook.get_n_pages (); i++) {
                var page = notebook.get_nth_page (i) as TextE.Page;
                if (page != null && page.has_unsaved_changes) {
                    return false;
                }
            }
            return true;
        }

        private async void confirm_close_all_async () {
            for (int i = 0; i < notebook.get_n_pages (); i++) {
                var page = notebook.get_nth_page (i) as TextE.Page;
                if (page == null) {
                    continue;
                }
                if (page.has_unsaved_changes) {
                    var choice = yield Dialogs.confirm_unsaved (this, page.title);
                    if (choice == Dialogs.UnsavedChoice.CANCEL) {
                        closing = false;
                        return;
                    }
                    if (choice == Dialogs.UnsavedChoice.SAVE) {
                        select_page (page);
                        bool saved = yield page.save ();
                        if (!saved) {
                            closing = false;
                            return;
                        }
                    }
                }
            }
            destroy ();
        }

        /** 切换到下一个标签（循环）。 */
        private void next_tab () {
            var count = notebook.get_n_pages ();
            if (count <= 1) {
                return;
            }
            var current = notebook.get_current_page ();
            notebook.set_current_page ((current + 1) % count);
        }

        /** 切换到上一个标签（循环）。 */
        private void prev_tab () {
            var count = notebook.get_n_pages ();
            if (count <= 1) {
                return;
            }
            var current = notebook.get_current_page ();
            notebook.set_current_page ((current - 1 + count) % count);
        }

        /* ------------------------------------------------------- 标签控件 */

        /**
         * 标签页标题控件：标题 + 未保存圆点 + 关闭按钮。
         */
        private class TabLabel : Gtk.Box {
            public unowned TextE.Page page;
            private Gtk.Label title_label;
            private Gtk.Image modified_dot;

            public TabLabel (TextE.Page page) {
                Object (orientation: Gtk.Orientation.HORIZONTAL, spacing: 6);
                this.page = page;
                add_css_class ("texte-tab");

                modified_dot = new Gtk.Image.from_icon_name ("media-record-symbolic");
                modified_dot.pixel_size = 8;
                modified_dot.add_css_class ("texte-tab-dot");
                append (modified_dot);

                title_label = new Gtk.Label ("");
                title_label.ellipsize = Pango.EllipsizeMode.MIDDLE;
                title_label.max_width_chars = 24;
                append (title_label);

                var close = new Gtk.Button ();
                close.icon_name = "window-close-symbolic";
                close.add_css_class ("flat");
                close.add_css_class ("circular");
                close.add_css_class ("texte-tab-close");
                close.tooltip_text = _("关闭标签页");
                close.clicked.connect (() => {
                    var win = (TextE.Window) get_root ();
                    if (win != null) {
                        win.close_page_clicked.begin (page);
                    }
                });
                append (close);
            }

            public void set_page_title (string title, bool modified) {
                title_label.label = title;
                modified_dot.visible = modified;
                tooltip_text = modified ? _("%s（未保存）").printf (title) : title;
            }
        }
    }
}
