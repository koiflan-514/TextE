# src/meson.build —— TextE 可执行目标
# Copyright (C) 2026 TextE contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# 源文件清单与 PLAN.md §4/§8 完全一致，按工作包分组仅为可读性。
# 并行开发期文件可能尚未创建：缺失的源会被跳过并在 summary 中列出，
# 因此 `meson setup` 永远成功；等对应工作包交付后重新配置即可纳入编译。

# --- WP-3 应用外壳与 UI -----------------------------------------------------
texte_wp3_sources = [
  'main.vala',
  'application.vala',
  'window.vala',
  'page.vala',
  'platform.vala',
  'ui/statusbar.vala',
  'ui/find-bar.vala',
  'ui/encoding-dialog.vala',
  'ui/settings-dialog.vala',
  'ui/confirm-dialogs.vala',
  'ui/menu.vala',
]

# --- WP-2 GtkSourceView5 集成 ----------------------------------------------
texte_wp2_sources = [
  'source/language-support.vala',
  'source/source-view-factory.vala',
  'source/highlight-controller.vala',
]

# --- WP-1 文档核心（编码/IO/二进制） ---------------------------------------
texte_wp1_sources = [
  'document/document.vala',
  'document/file-loader.vala',
  'document/file-saver.vala',
  'document/binary-detector.vala',
  'document/encoding-detector.vala',
  'document/encoding-table.vala',
  'document/file-limits.vala',
]

# 只保留实际存在的文件；同时记录缺失项，便于构建日志定位“等待 WP-x”。
texte_missing_sources = []
texte_app_sources = []
foreach src : texte_wp3_sources + texte_wp2_sources + texte_wp1_sources
  if fs.exists(src)
    texte_app_sources += files(src)
  else
    texte_missing_sources += src
  endif
endforeach

# WP-1 纯逻辑源单独导出：单元测试链接它（不需要 GTK 窗口，但需要 GtkSource.Buffer 类型）。
texte_core_sources = []
texte_wp1_complete = true
foreach src : texte_wp1_sources
  if fs.exists(src)
    texte_core_sources += files(src)
  else
    texte_wp1_complete = false
  endif
endforeach

# WP-2 源（高亮相关单元测试需要）；与 WP-1 合起来供 test-highlight 链接。
texte_highlight_sources = texte_core_sources
texte_wp2_complete = true
foreach src : texte_wp2_sources
  if fs.exists(src)
    texte_highlight_sources += files(src)
  else
    texte_wp2_complete = false
  endif
endforeach

if texte_missing_sources.length() > 0
  message('尚未就位的源文件（等待对应工作包）：\n  ' + '\n  '.join(texte_missing_sources) +
          '\n提示：新文件落地后需重新配置才会纳入编译：meson setup --reconfigure build')
endif

# --- GResource（WP-3 提供 data/resources.gresource.xml 与 style.css 等）----
texte_gresource = []
if fs.exists('../data/resources.gresource.xml')
  texte_gresource = gnome.compile_resources(
    'texte-resources',
    '../data/resources.gresource.xml',
    source_dir: '../data',
    c_name: 'texte',
  )
else
  message('data/resources.gresource.xml 尚未就位（等待 WP-3），暂不编译资源。')
endif

# --- 构建期配置（D4：注入项目版本）-----------------------------------------
# Vala 的 -D 仅支持符号、不支持带值宏，故由模板生成 config.vala，暴露
# `TextE.VERSION`（public const string）供各包（如 WP-3 关于对话框）消费。
# 对外契约：TextE.VERSION == meson.project_version()（当前 "0.1.0"）。
texte_config = configure_file(
  input: 'config.vala.in',
  output: 'config.vala',
  configuration: configuration_data({
    'VERSION': meson.project_version(),
  }),
)

# --- 可执行文件 -------------------------------------------------------------
# 只有入口 main.vala 存在时才建目标：Vala 缺少 main 会链接失败，
# 而“缺其他源”的编译错误应由对应工作包补齐，不属于构建骨架的缺陷。
if fs.exists('main.vala')
  executable('texte',
    texte_app_sources + texte_gresource + texte_config,
    dependencies: texte_deps,
    install: true,
  )
else
  message('src/main.vala 尚未就位（等待 WP-3），本轮不生成 texte 可执行目标。')
endif
