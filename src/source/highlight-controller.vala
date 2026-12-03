/* highlight-controller.vala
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
     * 高亮控制器（WP-2）：只对 document.buffer 设 language / style_scheme / highlight_syntax。
     *
     * 职责：
     *   - 依据来源（文件名 / content-type / 首行）自动选择语言；
     *   - 按亮/暗选择 scheme（跟随系统 prefer-dark 或设置覆盖）；
     *   - 大文件/超长行/超多行时关闭高亮并发出信号，供状态栏提示。
     *
     * 边界：不修改文档内容、不写文件、不使用 GtkSource.FileLoader。
     */
    public class HighlightController : GLib.Object {

        /** 大文件高亮降级阈值：文件字节数。 */
        public const int64 HIGHLIGHT_MAX_BYTES = SourceViewFactory.HIGHLIGHT_MAX_BYTES;

        /** 大文件高亮降级阈值：单行字符数。 */
        public const int MAX_LINE_LENGTH = SourceViewFactory.MAX_LINE_LENGTH;

        /** 大文件高亮降级阈值：行数。 */
        public const int MAX_LINE_COUNT = SourceViewFactory.MAX_LINE_COUNT;

        /** 设置中高亮总开关的键名（schema org.texte.TextE）。 */
        public const string KEY_HIGHLIGHT_SYNTAX = "highlight-enabled";

        /** 设置中首选浅色 scheme 的键名。 */
        public const string KEY_SCHEME_LIGHT = "light-scheme";

        /** 设置中首选深色 scheme 的键名。 */
        public const string KEY_SCHEME_DARK = "dark-scheme";

        /** 设置中亮暗模式的键名（枚举 org.texte.TextE.ThemeMode：system/light/dark）。 */
        public const string KEY_THEME_MODE = "theme-mode";

        private GtkSource.View view;
        private TextE.Document document;
        private GLib.Settings settings;
        private ulong settings_changed_handler = 0;
        private ulong theme_handler = 0;
        private Gtk.Settings? gtk_settings = null;
        private bool disposed = false;
        private bool dark_state = false;

        /** 高亮总开关是否开启（映射到 document.buffer.highlight_syntax）。 */
        public bool enabled {
            get { return document.buffer.highlight_syntax; }
            set { document.buffer.highlight_syntax = value; }
        }

        /** 亮/暗状态（true=深色）。设置变化时由 GSettings 驱动。 */
        public bool dark {
            get { return dark_state; }
            set {
                if (dark_state == value) {
                    return;
                }
                dark_state = value;
                apply_scheme ();
            }
        }

        /** 当前 GtkSource.Language 的 id；未识别（纯文本）时为 null。 */
        public string? language_id {
            get {
                var language = document.buffer.language;
                return language != null ? language.id : null;
            }
        }

        /**
         * @param view     GtkSource.View（与 document.buffer 绑定）
         * @param document WP-1 的文档对象
         * @param settings GSettings（schema org.texte.TextE）
         */
        public HighlightController (GtkSource.View view,
                                    TextE.Document document,
                                    GLib.Settings settings) {
            this.view = view;
            this.document = document;
            this.settings = settings;

            // 初始亮暗：theme-mode（system/light/dark）优先，system 时跟随 GTK 主题
            this.dark_state = resolve_dark ();

            // 设置变化时：高亮开关 / 亮暗 / 首选 scheme 需要即时生效
            this.settings_changed_handler = settings.changed.connect (on_settings_changed);

            // 跟随系统亮暗：Gtk.Settings 的 "gtk-theme-name" 变化即系统偏好变化
            var gtk_settings = Gtk.Settings.get_default ();
            if (gtk_settings != null) {
                this.gtk_settings = gtk_settings;
                this.theme_handler = gtk_settings.notify["gtk-theme-name"].connect (
                    on_gtk_theme_changed);
            }
        }

        /**
         * 在 dispose 阶段（而非析构函数）断开外部信号。
         *
         * 原因：GLib 2.90 的 GSettings 在销毁时会自行断开其所有处理者，若等到
         * 析构函数里再 disconnect 会触发 "has no handler with id" 的 CRITICAL；
         * 且 Gtk.Settings 可能比本对象存活更久，提前断开可避免回调打到半析构对象。
         */
        public override void dispose () {
            if (!disposed) {
                disposed = true;
                if (settings_changed_handler != 0 && settings != null) {
                    if (GLib.SignalHandler.is_connected (settings, settings_changed_handler)) {
                        settings.disconnect (settings_changed_handler);
                    }
                    settings_changed_handler = 0;
                }
                if (theme_handler != 0 && gtk_settings != null) {
                    if (GLib.SignalHandler.is_connected (gtk_settings, theme_handler)) {
                        gtk_settings.disconnect (theme_handler);
                    }
                    theme_handler = 0;
                }
            }
            base.dispose ();
        }

        /**
         * 依据来源自动设 language（filename/content_type/first_line），并刷新 scheme。
         *
         * @param filename     文件名（basename 或路径，可为 null）
         * @param content_type MIME 类型（可为 null）
         * @param first_line   文件首行（可为 null）
         */
        public void refresh_language (string? filename,
                                      string? content_type,
                                      string? first_line) {
            var language = LanguageSupport.guess (filename, content_type, first_line);
            var buffer = document.buffer;

            // 仅在变化时设置，避免触发不必要的重高亮
            var current = buffer.language;
            bool changed = false;
            if (current == null && language != null) {
                changed = true;
            } else if (current != null && language == null) {
                changed = true;
            } else if (current != null && language != null && current.id != language.id) {
                changed = true;
            }

            if (changed) {
                buffer.language = language;
                language_changed ();
            }

            apply_scheme ();
        }

        /** 按 dark + 首选 scheme 设置 buffer.style_scheme。 */
        public void apply_scheme () {
            string? preferred = resolve_preferred_scheme_id ();
            var scheme = LanguageSupport.scheme_for (dark_state, preferred);
            document.buffer.style_scheme = scheme;
        }

        /**
         * 大文件降级：超过阈值则关闭 highlight_syntax，并 emit 信号供状态栏提示。
         *
         * 阈值（与 SPEC FR-6/FR-9 一致）：
         *   file_size > 2 MiB 或 max_line_length > 65536 或 line_count > 750000
         *
         * @param file_size       文件字节数
         * @param max_line_length 最长行字符数
         * @param line_count      行数
         */
        public void update_for_size (int64 file_size, int max_line_length, int line_count) {
            bool too_big = file_size > HIGHLIGHT_MAX_BYTES
                || max_line_length > MAX_LINE_LENGTH
                || line_count > MAX_LINE_COUNT;

            if (too_big) {
                // 性能优先：强制关闭（即使设置里开着高亮）
                document.buffer.highlight_syntax = false;
                highlight_disabled_for_performance ();
            } else {
                // 回到正常尺寸：恢复用户设置中的高亮开关
                document.buffer.highlight_syntax = get_bool_setting (KEY_HIGHLIGHT_SYNTAX, true);
            }
        }

        /** 读取设置中的布尔值；键不存在时返回 fallback。 */
        private bool get_bool_setting (string key, bool fallback) {
            if (settings == null || !settings.settings_schema.has_key (key)) {
                return fallback;
            }
            return settings.get_boolean (key);
        }

        /** 读取设置中的字符串；键不存在时返回 null。 */
        private string? get_string_setting (string key) {
            if (settings == null || !settings.settings_schema.has_key (key)) {
                return null;
            }
            string value = settings.get_string (key);
            return value != "" ? value : null;
        }

        /**
         * 解析当前是否深色：theme-mode = "dark" 强制深色，"light" 强制浅色，
         * "system"（默认）跟随系统 prefer-dark。
         */
        private bool resolve_dark () {
            switch (get_theme_mode ()) {
                case "dark":
                    return true;
                case "light":
                    return false;
                default:
                    return is_system_dark ();
            }
        }

        /** 读取 theme-mode 字符串（键缺失时按 "system" 处理）。 */
        private string get_theme_mode () {
            if (settings == null || !settings.settings_schema.has_key (KEY_THEME_MODE)) {
                return "system";
            }
            return settings.get_string (KEY_THEME_MODE);
        }

        /** 读取系统 prefer-dark（GTK Settings）。无显示环境时返回 false。 */
        private bool is_system_dark () {
            var gtk_settings = Gtk.Settings.get_default ();
            if (gtk_settings == null) {
                return false;
            }
            // gtk_application_prefer_dark_theme 自 GTK 4.20 起弃用，优先看主题名
            string? theme = gtk_settings.gtk_theme_name;
            if (theme != null && theme.down ().contains ("dark")) {
                return true;
            }
            // 兼容旧主题设置（弃用属性，仅在主题名不含 dark 时作为补充判断）
            GLib.Value dark_value = GLib.Value (typeof (bool));
            gtk_settings.get_property ("gtk-application-prefer-dark-theme", ref dark_value);
            return dark_value.get_boolean ();
        }

        /** 首选 scheme id：按当前亮暗取 light-scheme / dark-scheme。 */
        private string? resolve_preferred_scheme_id () {
            return dark_state ? get_string_setting (KEY_SCHEME_DARK)
                              : get_string_setting (KEY_SCHEME_LIGHT);
        }

        /** 系统主题变化：若设置为“跟随系统”，则刷新亮暗与 scheme。 */
        private void on_gtk_theme_changed (GLib.Object obj, GLib.ParamSpec pspec) {
            string mode = get_theme_mode ();
            if (mode != "system") {
                return;
            }
            bool value = is_system_dark ();
            if (dark_state != value) {
                dark_state = value;
                apply_scheme ();
            }
        }

        /** GSettings 变化回调：仅处理高亮开关与 scheme 相关键。 */
        private void on_settings_changed (string key) {
            switch (key) {
                case KEY_HIGHLIGHT_SYNTAX:
                    document.buffer.highlight_syntax = get_bool_setting (KEY_HIGHLIGHT_SYNTAX, true);
                    break;
                case KEY_SCHEME_LIGHT:
                case KEY_SCHEME_DARK:
                    apply_scheme ();
                    break;
                case KEY_THEME_MODE:
                    bool value = resolve_dark ();
                    if (dark_state != value) {
                        dark_state = value;
                        apply_scheme ();
                    }
                    break;
                default:
                    break;
            }
        }

        /** 因大文件/超长行/超多行关闭了高亮（状态栏应提示“已为性能关闭高亮”）。 */
        public signal void highlight_disabled_for_performance ();

        /** 当前语言发生变化（含变为 null）。 */
        public signal void language_changed ();
    }
}
