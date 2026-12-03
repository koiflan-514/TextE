/* source-view-factory.vala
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
     * GtkSource.View 工厂（WP-2）。
     *
     * 只做“视图配置”：绑定到 document.buffer，设置等宽字体、行号、自动缩进、
     * tab 宽度、当前行高亮等。**不**做任何文件 IO，也不使用 GtkSource.FileLoader。
     */
    public class SourceViewFactory : GLib.Object {

        /** 等宽字体族（带引号，供 Pango 解析）；与 TextE.Platform.monospace_font_css 保持一致。 */
        public const string MONOSPACE_FAMILIES =
            "\"Noto Sans Mono CJK SC\", \"JetBrains Mono\", \"Source Code Pro\", monospace";

        /** 默认字号（pt）；0 表示沿用系统默认。schema 中 font-size 为 double。 */
        public const double DEFAULT_FONT_SIZE = 0.0;

        /** 默认 tab 宽度（空格数）。 */
        public const uint DEFAULT_TAB_WIDTH = 4;

        /** 大文件降级阈值（与 TextE.FileLimits.HIGHLIGHT_MAX_BYTES 对齐；此处独立常量便于无 WP-1 时自洽）。 */
        public const int64 HIGHLIGHT_MAX_BYTES = 2 * 1024 * 1024;

        /** 单行最大字符数阈值（超过则关闭高亮）。 */
        public const int MAX_LINE_LENGTH = 65536;

        /** 行数最大阈值（超过则关闭高亮）。 */
        public const int MAX_LINE_COUNT = 750000;

        /**
         * 创建并配置一个绑定到 document.buffer 的 GtkSource.View。
         *
         * @param document WP-1 的文档对象（提供 GtkSource.Buffer）
         * @param settings GSettings（schema org.texte.TextE）
         * @return 已配置好的视图
         */
        public static GtkSource.View create (TextE.Document document, GLib.Settings settings) {
            var view = new GtkSource.View.with_buffer (document.buffer);
            apply_defaults (view, settings);
            return view;
        }

        /**
         * 按 GSettings 应用视图默认值。可在视图创建后、设置变化时重复调用。
         *
         * @param view     目标视图
         * @param settings GSettings（schema org.texte.TextE）
         */
        public static void apply_defaults (GtkSource.View view, GLib.Settings settings) {
            // 1. 字体：显式等宽字体族，避免中文回退到“宋体”
            apply_font (view, settings);

            // 2. 行号（默认关，FR-7）
            view.show_line_numbers = get_bool (settings, "show-line-numbers", false);

            // 3. 自动缩进 + 插入空格替代 tab + tab 宽度
            //    schema 中无 auto-indent / insert-spaces 键，按编辑器惯例默认开启
            view.auto_indent = true;
            view.insert_spaces_instead_of_tabs = true;
            uint tab_width = get_uint (settings, "tab-width", DEFAULT_TAB_WIDTH);
            if (tab_width == 0) {
                tab_width = DEFAULT_TAB_WIDTH;
            }
            view.tab_width = tab_width;
            view.indent_width = (int) tab_width;

            // 4. 当前行高亮（默认开）
            view.highlight_current_line = get_bool (settings, "highlight-current-line", true);

            // 5. 自动换行（默认开，FR-7；schema 键名 wrap-lines）
            view.wrap_mode = get_bool (settings, "wrap-lines", true)
                ? Gtk.WrapMode.WORD_CHAR
                : Gtk.WrapMode.NONE;

            // 6. 其他编辑体验（仅基础编辑，不引入 IDE 功能）
            view.smart_home_end = GtkSource.SmartHomeEndType.BEFORE;
            view.background_pattern = GtkSource.BackgroundPatternType.GRID;

            // 7. 高亮语法开关（默认开；大文件由 HighlightController 另行降级）
            //    schema 键名 highlight-enabled
            var buffer = view.buffer as GtkSource.Buffer;
            if (buffer != null) {
                buffer.highlight_syntax = get_bool (settings, "highlight-enabled", true);
                buffer.highlight_matching_brackets = true;
            }

            // 8. 只读/编辑基础属性
            view.editable = true;
            view.cursor_visible = true;
        }

        /**
         * 按设置应用字体。使用 schema 的 "font-family"（字符串，空串=默认等宽族）与
         * "font-size"（double，pt；<=0 表示不指定）。若键缺失则使用内置默认值，不抛异常。
         *
         * GtkSource.View 的 vapi 未暴露 font_desc 属性，故通过自建 CSS 提供器
         * 注入到 "texte-source-font" 类，保证中文等宽字体优先。
         */
        public static void apply_font (GtkSource.View view, GLib.Settings settings) {
            string family = get_string (settings, "font-family", "");
            if (family.strip () == "") {
                family = MONOSPACE_FAMILIES;
            }
            double size = get_double (settings, "font-size", DEFAULT_FONT_SIZE);

            string font_size_css = size > 0.0 ? "font-size: %gpt; ".printf (size) : "";
            string css = "textview.texte-source-font { %sfont-family: %s; }".printf (
                font_size_css, family);

            // 惰性创建全局 CSS 提供器（display 必须已就绪）
            if (font_provider == null) {
                font_provider = new Gtk.CssProvider ();
            }
            // load_from_string 解析失败只会产生警告，不抛异常（不崩溃，退化为默认字体）
            font_provider.load_from_string (css);

            var display = Gdk.Display.get_default ();
            if (display != null) {
                if (!font_provider_installed) {
                    Gtk.StyleContext.add_provider_for_display (display, font_provider,
                        Gtk.STYLE_PROVIDER_PRIORITY_APPLICATION);
                    font_provider_installed = true;
                }
            }

            view.add_css_class ("texte-source-font");
        }

        /** 字体 CSS 提供器（全局复用，避免每次创建视图都追加一个提供器）。 */
        private static Gtk.CssProvider? font_provider = null;
        private static bool font_provider_installed = false;

        /** 安全读取布尔设置；键不存在时返回 fallback（避免 schema 版本差异导致崩溃）。 */
        private static bool get_bool (GLib.Settings settings, string key, bool fallback) {
            if (!settings.settings_schema.has_key (key)) {
                return fallback;
            }
            return settings.get_boolean (key);
        }

        /** 安全读取浮点设置；键不存在时返回 fallback。 */
        private static double get_double (GLib.Settings settings, string key, double fallback) {
            if (!settings.settings_schema.has_key (key)) {
                return fallback;
            }
            return settings.get_double (key);
        }

        /** 安全读取无符号整数设置；键不存在时返回 fallback。 */
        private static uint get_uint (GLib.Settings settings, string key, uint fallback) {
            if (!settings.settings_schema.has_key (key)) {
                return fallback;
            }
            var value = settings.get_value (key);
            if (value.is_of_type (GLib.VariantType.UINT32)) {
                return value.get_uint32 ();
            }
            if (value.is_of_type (GLib.VariantType.INT32)) {
                return (uint) value.get_int32 ();
            }
            return fallback;
        }

        /** 安全读取字符串设置；键不存在时返回 fallback。 */
        private static string get_string (GLib.Settings settings, string key, string fallback) {
            if (!settings.settings_schema.has_key (key)) {
                return fallback;
            }
            return settings.get_string (key);
        }
    }
}
