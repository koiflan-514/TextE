/* application.vala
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
     * 应用对象：单实例（D-Bus 激活）、全局设置、全局动作、早启动环境。
     *
     * - startup 时加载 GResource CSS（/org/texte/TextE/style.css）并创建 GSettings；
     * - open 处理命令行文件参数与“再次启动交给已有实例”的文件；
     * - 全局动作（app.*）统一在此注册，并转发到活动窗口的本地动作（win.*）。
     */
    public class Application : Gtk.Application {
        public const string APP_ID = "org.texte.TextE";
        public const string RESOURCE_PREFIX = "/org/texte/TextE";
        public const string CSS_RESOURCE = RESOURCE_PREFIX + "/style.css";

        /** GSettings schema id（与 data/org.texte.TextE.gschema.xml 一致）。 */
        private const string SCHEMA_ID = "org.texte.TextE";

        /** 应用设置；schema 缺失时为 null（启动不崩溃，设置不持久化）。 */
        public GLib.Settings? settings { get; private set; }

        /**
         * 版本号（D4）：统一取自 WP-4 的 meson 生成源 `config.vala` 中的 TextE.VERSION
         * （值来自 meson.project_version()）。不再使用硬编码的 "0.1.0-dev"。
         */
        public string version_string { get { return TextE.VERSION; } }

        /** 转发到窗口的本地动作名（无参数）。 */
        private const string[] FORWARDED_ACTIONS = {
            "new-tab", "open", "save", "save-as", "close-tab", "undo", "redo",
            "cut", "copy", "paste", "select-all", "find", "replace", "settings",
            "about", "zoom-in", "zoom-out", "zoom-reset", "toggle-wrap",
            "toggle-line-numbers", "toggle-highlight", "reopen-as-choose",
            "next-tab", "prev-tab"
        };

        /** 带字符串参数的转发动作名。 */
        private const string[] FORWARDED_STRING_ACTIONS = { "reopen-as", "newline-set" };

        /** 已注册的应用级动作（便于批量挂到 Gtk.Application 的 GActionMap）。 */
        private GLib.GenericArray<GLib.Action> app_actions = new GLib.GenericArray<GLib.Action> ();

        public Application () {
            Object (application_id: APP_ID, flags: GLib.ApplicationFlags.HANDLES_OPEN);
            // 版本号直接读取 TextE.VERSION（跨包契约，见 version_string 注释）。
        }

        protected override void startup () {
            base.startup ();

            // GSettings：schema 未安装时（开发期未设 GSETTINGS_SCHEMA_DIR）优雅降级。
            // GSettings 构造在 Vala 绑定中不声明可抛异常（实际 C API 会 abort），
            // 因此先用 SettingsSchemaSource 检测 schema 是否存在，缺失时优雅降级。
            var schema_source = GLib.SettingsSchemaSource.get_default ();
            var schema = schema_source != null ? schema_source.lookup (SCHEMA_ID, true) : null;
            if (schema != null) {
                settings = new GLib.Settings.full (schema, null, null);
            } else {
                settings = null;
                GLib.warning ("TextE: 设置 schema %s 未安装（开发期请设置 GSETTINGS_SCHEMA_DIR），"
                              + "设置将不会持久化。", SCHEMA_ID);
            }

            apply_css ();
            apply_theme_mode ();
            watch_theme_changes ();
            install_actions (null);
        }

        /** 加载并注册应用 CSS（资源编译自 data/resources.gresource.xml）。 */
        private void apply_css () {
            var display = Gdk.Display.get_default ();
            if (display == null) {
                return;
            }
            var provider = new Gtk.CssProvider ();
            provider.load_from_resource (CSS_RESOURCE);
            Gtk.StyleContext.add_provider_for_display (display, provider,
                                                       Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
        }

        /** 按 theme-mode 设置 GTK 主题（跟随系统 / 强制浅色 / 强制深色）。 */
        private void apply_theme_mode () {
            var gtk_settings = Gtk.Settings.get_default ();
            if (gtk_settings == null || settings == null) {
                return;
            }
            var mode = settings.get_string ("theme-mode");
            if (mode == "dark") {
                gtk_settings.gtk_application_prefer_dark_theme = true;
            } else if (mode == "light") {
                gtk_settings.gtk_application_prefer_dark_theme = false;
            } else {
                // system：不强制覆盖，由 GTK 跟随系统 prefer-dark。
                gtk_settings.reset_property ("gtk-application-prefer-dark-theme");
            }
        }

        private void watch_theme_changes () {
            if (settings == null) {
                return;
            }
            settings.changed["theme-mode"].connect (() => {
                apply_theme_mode ();
                // 所有页按新亮暗重设配色方案。
                unowned var windows = get_windows ();
                foreach (var w in windows) {
                    var win = w as TextE.Window;
                    if (win != null) {
                        win.refresh_theme ();
                    }
                }
            });
        }

        /**
         * 安装全部全局动作（app.*）。
         *
         * 应用级动作（新建窗口/退出/按 URI 打开）在此实现；其余转发到活动窗口的
         * 本地 win.* 动作。动作在启动时安装一次，之后可在任意窗口激活。
         * @param win 保留参数以符合 PLAN §3.17 契约；转发目标总是当前活动窗口
         */
        public void install_actions (TextE.Window? win) {
            app_actions.add (build_new_window_action ());
            app_actions.add (build_quit_action ());
            app_actions.add (build_open_uri_action ());
            var forwarded = build_forwarded_actions ();
            for (int i = 0; i < forwarded.length; i++) {
                app_actions.add (forwarded[i]);
            }

            // Gtk.Application 实现 GActionMap；逐个加入（动作名即 app.<name>）。
            unowned GLib.ActionMap map = this;
            for (int i = 0; i < app_actions.length; i++) {
                map.add_action (app_actions[i]);
            }
        }

        /* ------------------------------------------------------ 动作构造 */

        private GLib.Action build_new_window_action () {
            var action = new GLib.SimpleAction ("new-window", null);
            action.activate.connect (() => {
                create_window ();
            });
            return action;
        }

        private GLib.Action build_quit_action () {
            var action = new GLib.SimpleAction ("quit", null);
            action.activate.connect (() => {
                quit_all ();
            });
            return action;
        }

        private GLib.Action build_open_uri_action () {
            var action = new GLib.SimpleAction ("open-uri", new GLib.VariantType ("s"));
            action.activate.connect ((param) => {
                if (param != null) {
                    open_file_in_window (GLib.File.new_for_uri (param.get_string ()));
                }
            });
            return action;
        }

        /** 转发到窗口本地动作的全局动作集合。 */
        private GLib.GenericArray<GLib.Action> build_forwarded_actions () {
            var result = new GLib.GenericArray<GLib.Action> ();
            foreach (var name in FORWARDED_ACTIONS) {
                var action = new GLib.SimpleAction (name, null);
                action.activate.connect (() => {
                    forward_to_window (name, null);
                });
                result.add (action);
            }
            foreach (var name in FORWARDED_STRING_ACTIONS) {
                var action = new GLib.SimpleAction (name, new GLib.VariantType ("s"));
                action.activate.connect ((param) => {
                    forward_to_window (name, param);
                });
                result.add (action);
            }
            return result;
        }

        private void forward_to_window (string name, GLib.Variant? param) {
            var win = active_window;
            if (win == null) {
                win = create_window ();
            }
            if (win == null) {
                return;
            }
            // 以窗口控件为起点激活 win.* 动作（GTK 会沿控件层级查找动作组）。
            TextE.Gtkx.activate_window_action ((Gtk.Widget) win, "win." + name, param);
        }

        /** 当前活动窗口（无活动窗口时取第一个）。语义同 Gtk.Application.active_window，但返回 Window 类型。 */
        private new TextE.Window? active_window {
            get {
                var window = get_active_window ();
                if (window is TextE.Window) {
                    return (TextE.Window) window;
                }
                unowned var windows = get_windows ();
                if (windows.length () > 0) {
                    return windows.nth_data (0) as TextE.Window;
                }
                return null;
            }
        }

        /** 新建窗口（总带一个空白标签）。 */
        public TextE.Window create_window () {
            var window = new TextE.Window (this);
            window.present ();
            return window;
        }

        /** 关闭全部窗口；各窗口自行处理未保存确认。 */
        public void quit_all () {
            unowned var windows = get_windows ();
            if (windows.length () == 0) {
                quit ();
                return;
            }
            for (int i = (int) windows.length () - 1; i >= 0; i--) {
                var window = windows.nth_data (i);
                if (window != null) {
                    window.close ();
                }
            }
        }

        private void open_file_in_window (GLib.File file) {
            var win = active_window;
            if (win == null) {
                // create_window() 内部已 present；此处不能再次 present，
                // 否则 GTK 会触发 “Window is already mapped” 断言并中止后续初始化。
                win = create_window ();
            }
            if (win != null) {
                // 交给窗口：窗口若尚在初始化（无标签），由它暂存并在就绪后打开（D5）。
                win.request_open_file (file);
            }
        }

        /* ---------------------------------------------------------- 激活 */

        protected override void activate () {
            var win = active_window;
            if (win == null) {
                win = create_window ();
            } else {
                win.present ();
            }
        }

        /**
         * 处理命令行文件参数与其他实例转交的文件（SPEC AC-1.3：不产生第二个进程）。
         */
        protected override void open (GLib.File[] files, string hint) {
            if (files.length == 0) {
                activate ();
                return;
            }
            foreach (var file in files) {
                open_file_in_window (file);
            }
            var win = active_window;
            if (win != null) {
                win.present ();
            } else {
                // 尚无窗口时创建并呈现（create_window 已 present）。
                activate ();
            }
        }
    }
}
