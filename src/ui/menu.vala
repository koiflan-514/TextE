/* menu.vala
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
     * 主菜单与动作定义。
     *
     * 设计：菜单项只引用全局动作名（app.*），Window 以同名的本地动作
     * （win.*，指向 Application 注册的 SimpleAction）来覆盖它们，
     * 这样当前构建未启用的功能（如保存/查找）不会以灰色项出现。
     * 快捷键由 Window 的 ShortcutController 绑定为同一动作名，避免重复实现。
     */
    public class MenuBuilder : GLib.Object {
        /** 主菜单：文件 / 编辑 / 视图 / 设置 / 关于。 */
        public static GLib.Menu build_main_menu () {
            var file = new GLib.Menu ();
            file.append (_("新建标签页"), "win.new-tab");
            file.append (_("新建窗口"), "win.new-window");
            file.append (_("打开…"), "win.open");
            file.append (_("保存"), "win.save");
            file.append (_("另存为…"), "win.save-as");
            file.append (_("关闭标签页"), "win.close-tab");
            file.append (_("退出"), "win.quit");

            var edit = new GLib.Menu ();
            edit.append (_("撤销"), "win.undo");
            edit.append (_("重做"), "win.redo");
            edit.append (_("剪切"), "win.cut");
            edit.append (_("复制"), "win.copy");
            edit.append (_("粘贴"), "win.paste");
            edit.append (_("全选"), "win.select-all");
            edit.append (_("查找…"), "win.find");
            edit.append (_("替换…"), "win.replace");
            edit.append (_("首选项…"), "win.settings");

            var view = build_view_menu ();

            var help = new GLib.Menu ();
            help.append (_("关于 TextE"), "win.about");

            var main = new GLib.Menu ();
            main.append_submenu (_("文件"), file);
            main.append_submenu (_("编辑"), edit);
            main.append_submenu (_("视图"), view);
            main.append_submenu (_("帮助"), help);
            return main;
        }

        /** 视图子菜单（显示/缩放/高亮/主题）。 */
        public static GLib.Menu build_view_menu () {
            var view = new GLib.Menu ();
            view.append (_("放大"), "win.zoom-in");
            view.append (_("缩小"), "win.zoom-out");
            view.append (_("恢复默认缩放"), "win.zoom-reset");
            var wrap = new GLib.Menu ();
            wrap.append (_("自动换行"), "win.toggle-wrap");
            wrap.append (_("显示行号"), "win.toggle-line-numbers");
            wrap.append (_("语法高亮"), "win.toggle-highlight");
            view.append_submenu (_("显示"), wrap);
            view.append (_("查找…"), "win.find");
            return view;
        }

        /**
         * 安装全部全局（app.*）动作。
         *
         * 动作处理函数在 Application 内部注册（需要访问应用级状态，如 settings、新建窗口）；
         * 未连接 Win 的实现仅为占位，窗口不存在时安全忽略。
         */
        public static void install_actions (TextE.Application app, TextE.Window? win) {
            // 由 Application.install_actions 统一实现；此处仅转发，保持接口契约。
            app.install_actions (win);
        }
    }
}
