# po/meson.build —— gettext 接线
# Copyright (C) 2026 TextE contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# 源码中的用户可见字符串统一中文并包 _()；默认运行即显示中文。
# LINGUAS 预留 en（po/en.po 为骨架，英文翻译后续补全）。
#
# 注意：POTFILES.in 已按 PLAN §8 的完整清单登记，但并行开发期部分源文件可能尚未就位，
# 此时 `meson compile -C build texte-pot` 会因 xgettext 找不到文件而失败。
# 这是**预期**的（清单先行、源文件后到），不影响 `meson setup` 与正常构建；
# 等各工作包源文件齐备后即可正常抽取。
i18n.gettext('texte', preset: 'glib')
