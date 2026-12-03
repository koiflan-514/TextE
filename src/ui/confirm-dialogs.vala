/* confirm-dialogs.vala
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
     * 阻塞式提示/确认对话框集合（全部基于 Gtk.AlertDialog）。
     *
     * 本类的静态 async 方法只返回用户的选择；不处理业务逻辑。
     * 兼容说明：`Gtk.AlertDialog.choose()` 在 GTK 4.16 才提供；本项目要求 ≥ 4.10，
     * 因此在低版本上退化为 `show()`（仅提示类）或自建模态窗口（需要返回值时）。
     */
    public class Dialogs : GLib.Object {
        /** “未保存修改”三选结果。 */
        public enum UnsavedChoice { SAVE, DISCARD, CANCEL }

        /*
         * 运行期探测 Gtk.AlertDialog.choose 是否存在。
         * gtk_alert_dialog_choose 是 GTK 4.16 新增 API；vapi 声明了它，但在 GTK 4.10–4.14
         * 上调用会因符号缺失而直接崩溃。因此先 dlsym 探测，再决定调用路径。
         */
        private static bool? has_alert_choose = null;

        private static bool alert_choose_available () {
            if (has_alert_choose == null) {
                bool found = false;
                void* sym = null;
                // 编译期链接了 libgmodule（GTK 的传递依赖），故直接引用符号是安全的。
                var module = GLib.Module.open (null, GLib.ModuleFlags.LAZY);
                if (module != null && module.symbol ("gtk_alert_dialog_choose", out sym) && sym != null) {
                    found = true;
                }
                has_alert_choose = found;
            }
            return has_alert_choose;
        }

        /**
         * 显示 AlertDialog 并等待用户选择按钮下标。
         * @param parent 父窗口（可为 null）
         * @param buttons 按钮标签（简体中文）
         * @param default_button 回车默认按钮下标
         * @param cancel_button 取消/Esc 按钮下标
         * @return 按下按钮的下标；对话框被关闭且无法确定时返回 cancel_button
         */
        public static async int ask (Gtk.Window? parent, string message, string? detail,
                                     string[] buttons, int default_button, int cancel_button) {
            var dialog = new Gtk.AlertDialog (message);
            dialog.detail = detail ?? "";
            dialog.modal = true;
            dialog.buttons = buttons;
            dialog.default_button = default_button;
            dialog.cancel_button = cancel_button;

            // GTK ≥ 4.16 提供异步 choose()。
            if (alert_choose_available ()) {
                try {
                    return yield dialog.choose (parent, null);
                } catch (GLib.Error e) {
                    // 对话框被外部销毁（如窗口关闭）视为取消。
                    return cancel_button;
                }
            }

            // 低版本无异步 API：由兜底的自建模态窗口取得选择（文案与按钮一致）。
            return yield ask_fallback (parent, message, detail, buttons, cancel_button);
        }

        /**
         * 大文件确认：8–64 MiB 先询问是否继续（SPEC FR-6 / AC-6.2）。
         * @return true 表示用户同意继续加载
         */
        public static async bool confirm_large_file (Gtk.Window? parent, int64 size) {
            var size_mib = (double) size / (1024.0 * 1024.0);
            var detail = _("该文件约 %.1f MiB，打开较大文件可能占用较多内存并减慢响应。\n是否继续打开？")
                .printf (size_mib);
            var index = yield ask (parent,
                                   _("文件较大，是否继续打开？"),
                                   detail,
                                   { _("_取消"), _("_继续打开") },
                                   1, 0);
            return index == 1;
        }

        /**
         * 二进制文件拒绝提示（仅“确定”，不提供强制打开；SPEC FR-5）。
         */
        public static async void binary_rejected (Gtk.Window? parent, string filename) {
            yield ask (parent,
                       _("该文件疑似二进制文件，TextE 不支持编辑"),
                       _("无法以文本方式打开“%s”。为空文件或纯文本文件后再试。").printf (filename),
                       { _("确定") },
                       0, 0);
        }

        /**
         * 通用错误提示。
         */
        public static async void error (Gtk.Window? parent, string message) {
            yield ask (parent, _("出错了"), message, { _("确定") }, 0, 0);
        }

        /**
         * 错误提示（带标题），对话框标题单独给出。
         */
        public static async void error_with_title (Gtk.Window? parent, string title, string message) {
            yield ask (parent, title, message, { _("确定") }, 0, 0);
        }

        /**
         * 未保存修改确认：保存 / 放弃 / 取消（SPEC FR-10）。
         * @param doc_title 文档标题（用于提示）
         */
        public static async UnsavedChoice confirm_unsaved (Gtk.Window? parent, string doc_title) {
            var index = yield ask (parent,
                                   _("是否保存对“%s”的修改？").printf (doc_title),
                                   _("如果不保存，所做修改将会丢失。"),
                                   { _("_取消"), _("不保存"), _("_保存") },
                                   2, 0);
            switch (index) {
            case 1:
                return UnsavedChoice.DISCARD;
            case 2:
                return UnsavedChoice.SAVE;
            default:
                return UnsavedChoice.CANCEL;
            }
        }

        /**
         * GTK < 4.16 的兜底实现：自建模态窗口，阻塞异步流程直到用户选择。
         * 仅用于少数环境；正常发行版（GTK ≥ 4.16）走 AlertDialog.choose()。
         */
        private static async int ask_fallback (Gtk.Window? parent, string message, string? detail,
                                               string[] buttons, int cancel_button) {
            var loop = new GLib.MainLoop ();
            int result = cancel_button;

            var window = new Gtk.Window ();
            window.modal = true;
            window.resizable = false;
            window.title = _("TextE");
            if (parent != null) {
                window.transient_for = parent;
            }

            var box = new Gtk.Box (Gtk.Orientation.VERTICAL, 12);
            box.margin_top = box.margin_bottom = box.margin_start = box.margin_end = 18;

            var label = new Gtk.Label (message);
            label.wrap = true;
            label.xalign = 0.0f;
            label.add_css_class ("title-4");
            box.append (label);

            if (detail != null && detail != "") {
                var detail_label = new Gtk.Label (detail);
                detail_label.wrap = true;
                detail_label.xalign = 0.0f;
                box.append (detail_label);
            }

            var button_box = new Gtk.Box (Gtk.Orientation.HORIZONTAL, 6);
            button_box.halign = Gtk.Align.END;
            button_box.margin_top = 6;

            for (int i = 0; i < buttons.length; i++) {
                var idx = i;
                var b = new Gtk.Button.with_label (buttons[i].replace ("_", ""));
                if (i == cancel_button) {
                    b.add_css_class ("suggested-action");
                }
                b.clicked.connect (() => {
                    result = idx;
                    loop.quit ();
                });
                button_box.append (b);
            }
            box.append (button_box);
            window.child = box;

            window.close_request.connect (() => {
                result = cancel_button;
                loop.quit ();
                return true;
            });

            window.present ();
            loop.run ();
            window.destroy ();
            return result;
        }
    }
}
