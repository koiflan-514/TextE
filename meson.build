# meson.build —— TextE 根构建定义
# Copyright (C) 2026 TextE contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# 说明：
#   * 本文件由 WP-4（构建/工程基座）独占维护，其他工作包只读。
#   * 并行开发期源文件可能尚未就位，故各 subdir 内对文件存在性做了守卫：
#     `meson setup` 必须始终成功，`ninja` 在缺源时只跳过对应目标。
#   * 新源文件就位后需重新配置：`meson setup --reconfigure build`。

project('texte', ['vala', 'c'],
  version: '0.1.0',
  license: 'GPL-3.0-or-later',
  license_files: 'COPYING',
  meson_version: '>=1.2',
  default_options: [
    'warning_level=2',
    'c_std=gnu11',
  ],
)

fs = import('fs')
gnome = import('gnome')
i18n = import('i18n')

# ---------------------------------------------------------------------------
# Vala 公共参数
# ---------------------------------------------------------------------------
# vendor vapi 目录：WP-1 提供 vapi/uchardet.vapi；
# 仅当发行版缺少 gtksourceview-5.vapi 时才由 WP-4 放置兜底文件（本机系统自带，无需）。
vapi_dir = meson.current_source_dir() / 'vapi'

add_project_arguments('--vapidir=' + vapi_dir, language: 'vala')
add_project_arguments('--target-glib=2.76', language: 'vala')

# gettext：Vala 侧需要 GETTEXT_PACKAGE 才能使用 _()（glib/gi18n-lib.h 强制要求）
add_project_arguments('--define=GETTEXT_PACKAGE="texte"', language: 'vala')
add_project_arguments('-DGETTEXT_PACKAGE="texte"', language: 'c')

# 运行期 locale 目录（供 bindtextdomain 使用；WP-3 可 extern 引用 LOCALEDIR）
add_project_arguments('-DLOCALEDIR="' + get_option('prefix') / get_option('localedir') + '"',
  language: 'c')

# ---------------------------------------------------------------------------
# 依赖
# ---------------------------------------------------------------------------
gtk_dep = dependency('gtk4', version: '>=4.10')
glib_dep = dependency('glib-2.0', version: '>=2.76')
gio_dep = dependency('gio-2.0', version: '>=2.76')
# gmodule-2.0：WP-3 的 ui/confirm-dialogs.vala 用 GLib.Module.open() 做运行时探测，
# 该符号在 libgmodule-2.0 中，Vala 绑定为独立的 gmodule-2.0 包（--pkg gmodule-2.0）。
# 必须显式声明依赖，不能靠硬编码 -lgmodule-2.0 链接旗标绕过。
gmodule_dep = dependency('gmodule-2.0', version: '>=2.76')
gsv_dep = dependency('gtksourceview-5', version: '>=5.10')

# uchardet 为可选依赖（默认开）；缺失时退化为候选编码尝试。
# 用 required:false 以便“选项为 true 但系统缺库”时优雅降级而非中断构建。
#
# ⚠️ 关键坑：Meson 对带 Vala 绑定的依赖会自动追加 `--pkg uchardet`，
# 而该包名要求 vapidir 中存在 uchardet.vapi。若只装了 libuchardet 的 .so
# 而 vapi/uchardet.vapi（WP-1 交付）尚未就位，valac 会以
# “Package `uchardet' not found in specified Vala API directories” 直接失败，
# 且失败的是**整个编译单元**（所有 Vala 源），会阻塞其他工作包。
# 因此这里必须同时检查 vapi 是否存在，缺失则按 UCHARDI=0 降级。
uchardet_dep = dependency('uchardet', version: '>=0.0.8',
  required: false,
  disabler: false,
)
uchardet_vapi = vapi_dir / 'uchardet.vapi'

texte_deps = [gtk_dep, glib_dep, gio_dep, gmodule_dep, gsv_dep]

if get_option('uchardet') and uchardet_dep.found() and fs.exists(uchardet_vapi)
  texte_deps += uchardet_dep
  # 注意：Vala 预处理器的语义——裸定义使 `#if UCHARDI` 为真，`#if UCHARDI == 1` 为假。
  # 因此约定：源文件统一使用 `#if UCHARDI` / `#if !UCHARDI`，不要写 `== 1`。
  add_project_arguments('--define=UCHARDI', language: 'vala')
  uchardet_enabled = true
else
  add_project_arguments('--define=UCHARDI=0', language: 'vala')
  uchardet_enabled = false
  if not get_option('uchardet')
    message('已按 -Duchardet=false 关闭 uchardet，编码识别退化为候选尝试（UCHARDI=0）。')
  elif not uchardet_dep.found()
    warning('未找到 libuchardet（或版本 < 0.0.8），已按 UCHARDI=0 编译：编码识别退化为候选尝试。')
  else
    warning('libuchardet 已安装但缺少 Vala 绑定 ' + uchardet_vapi +
            '（由 WP-1 交付）；暂按 UCHARDI=0 编译，避免 --pkg uchardet 阻断整个构建。')
  endif
endif

summary('uchardet（编码统计检测）', uchardet_enabled)
summary('GtkSourceView5', gsv_dep.version())
summary('GTK4', gtk_dep.version())

# ---------------------------------------------------------------------------
# 子目录
# ---------------------------------------------------------------------------
subdir('data')
subdir('src')
subdir('po')
subdir('tests')

# 安装后处理：编译 schema、更新桌面数据库与图标缓存
gnome.post_install(
  glib_compile_schemas: true,
  update_desktop_database: true,
  gtk_update_icon_cache: true,
)
