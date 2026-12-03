/* platform.vala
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
     * 填补 Vala 0.56 / GTK4 vapi 缺口的极薄封装。
     *
     * 缺失项只有一处：Gtk.Widget.add_controller 被 Gtk.ShortcutManager 的同名方法
     * 与参数类型遮蔽，无法以 Gtk.EventController 实参调用（拖放控制器需要它）。
     * gtk_widget_add_controller 是 GTK 4.0 起的公开 C API。
     *
     * 注意：GTK 4.24 已移除 gtk_widget_get_action_group 与
     * gtk_application_insert_action_group 两个 C 符号，激活动作一律改用
     * Gtk.Widget.activate_action_variant()（公有 vapi 方法）。
     */
    public class Gtkx : GLib.Object {
        [CCode (cname = "gtk_widget_add_controller", has_target = false)]
        public static extern void widget_add_controller (Gtk.Widget widget,
                                                         owned Gtk.EventController controller);

        [CCode (cname = "gtk_widget_insert_action_group", has_target = false)]
        public static extern void widget_insert_action_group (Gtk.Widget widget, string name,
                                                              GLib.ActionGroup? group);

        /**
         * 触发控件内建动作（例如 Gtk.TextView 的 "view" 组中
         * cut/copy/paste/undo/redo/select-all）。Wayland 剪贴板异步语义与撤销栈
         * 由控件自身处理，优先走这条路径。
         * @return true 表示动作组存在且动作已触发
         */
        public static bool activate_widget_action (Gtk.Widget widget, string group_name,
                                                   string action_name) {
            return widget.activate_action_variant (group_name + "." + action_name, null);
        }

        /** 触发本控件（或其应用/窗口）上的动作（Window 内的 win.* 动作）。 */
        public static bool activate_window_action (Gtk.Widget widget, string action_name,
                                                   GLib.Variant? param = null) {
            return widget.activate_action_variant (action_name, param);
        }
    }

    /**
     * 平台差异封装：默认换行/编码、等宽字体族、早期环境变量。
     *
     * 本期只交付 Linux/Wayland；Win32 分支仅是后续路线的最小占位（不构建）。
     * 平台差异只允许出现在此处（见 SPEC §6）。
     */
    public class Platform : GLib.Object {
        private const string FONT_CSS_LINUX =
            "\"Noto Sans Mono CJK SC\", \"JetBrains Mono\", \"DejaVu Sans Mono\", monospace";
        private const string FONT_CSS_WIN32 =
            "\"Cascadia Mono\", \"Consolas\", \"Noto Sans Mono CJK SC\", monospace";

        // Windows 判定：编译器预定义裸符号 WINDOWS（Linux 未定义）。
        // 注意 Vala 预处理约定：裸符号为真，不要写成 `#if WINDOWS == 1`。
#if WINDOWS
        private const bool _is_win32 = true;
#else
        private const bool _is_win32 = false;
#endif

        /** 是否运行在 Windows 上（编译期判断；Linux 恒为 false）。 */
        public static bool is_win32 { get { return _is_win32; } }

        /** 新建文档默认换行：Linux 为 lf，Win32 为 crlf。 */
        public static string default_newline { get { return is_win32 ? "crlf" : "lf"; } }

        /** 新建文档默认编码：UTF-8（无 BOM）。 */
        public static string default_encoding { get { return "UTF-8"; } }

        /** 等宽字体族 CSS 片段，显式指定以免回退到宋体（SPEC FR-14）。 */
        public static string monospace_font_css { get { return is_win32 ? FONT_CSS_WIN32 : FONT_CSS_LINUX; } }

        /**
         * 在 Gtk.init / Application.run 之前调用。
         * Win32：未显式设置 GSK_RENDERER 时设 "cairo"，规避 GTK 4.20+ Win32 EGL 回归；
         * 本期 Linux 上无操作。
         */
        public static void apply_early_env () {
            if (!is_win32) {
                return;
            }
            if (GLib.Environment.get_variable ("GSK_RENDERER") == null) {
                GLib.Environment.set_variable ("GSK_RENDERER", "cairo", false);
            }
        }
    }
}
