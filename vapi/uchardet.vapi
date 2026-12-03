/* uchardet.vapi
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

/* libuchardet 0.0.8 的最小干净绑定（仅函数签名，约 25 行）。
 * 库按 MPL-1.1 / GPL-2.0-or-later / LGPL-2.1-or-later 三选一许可，
 * TextE 以动态链接方式使用，按 GPL-2.0-or-later 声明（见 CONVENTIONS §1.3）。
 *
 * 说明：系统无 uchardet.h，vapi 仅提供 Vala 侧类型信息；C 原型由
 * encoding-detector.vala 在 #ifdef UCHARDI 块内以 [CCode (ccode = ...)]
 * 注入。不透明句柄以 void* 承载（ABI 与 uchardet* 等价）。 */

[CCode (cname = "uchardet_new")]
public static extern void* uchardet_new ();

[CCode (cname = "uchardet_delete")]
public static extern void uchardet_delete (void* det);

[CCode (cname = "uchardet_handle_data")]
public static extern size_t uchardet_handle_data (void* det, [CCode (array_length_type = "gsize")] uint8[] data);

[CCode (cname = "uchardet_data_end")]
public static extern size_t uchardet_data_end (void* det);

[CCode (cname = "uchardet_reset")]
public static extern void uchardet_reset (void* det);

[CCode (cname = "uchardet_get_charset")]
public static extern unowned string? uchardet_get_charset (void* det);
