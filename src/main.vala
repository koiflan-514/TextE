/* main.vala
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

/**
 * 程序入口。
 *
 * 输出中文、UTF-8；在 GTK 初始化前完成平台环境设置（见 TextE.Platform）。
 */
int main (string[] args) {
    // 终端/日志输出使用 UTF-8，避免中文消息乱码（区域设置缺失不致命）。
    // 注意：Vala 0.56 的 posix.vapi 不导出 setlocale，必须用 Intl.setlocale。
    Intl.setlocale (GLib.LocaleCategory.ALL, "");

    TextE.Platform.apply_early_env ();

    var app = new TextE.Application ();
    return app.run (args);
}
