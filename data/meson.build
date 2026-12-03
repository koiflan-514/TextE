# data/meson.build —— 资源、GSettings schema、桌面元数据
# Copyright (C) 2026 TextE contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# data/ 下的内容文件全部由 WP-3 提供；本文件只负责接线，
# 并对每个文件做存在性守卫，保证并行开发期 `meson setup` 成功。

# --- GSettings schema ------------------------------------------------------
# 开发期运行：GSETTINGS_SCHEMA_DIR=<build>/data ./build/src/texte
if fs.exists('org.texte.TextE.gschema.xml')
  gnome.compile_schemas(depend_files: files('org.texte.TextE.gschema.xml'))
  install_data('org.texte.TextE.gschema.xml',
    install_dir: get_option('datadir') / 'glib-2.0' / 'schemas',
  )
else
  message('data/org.texte.TextE.gschema.xml 尚未就位（等待 WP-3）。')
endif

# --- 桌面入口（i18n.merge_file 需要 po/ 就绪）------------------------------
if fs.exists('org.texte.TextE.desktop.in')
  desktop_file = i18n.merge_file(
    input: 'org.texte.TextE.desktop.in',
    output: 'org.texte.TextE.desktop',
    po_dir: '../po',
    type: 'desktop',
    install: true,
    install_dir: get_option('datadir') / 'applications',
  )
  # 有 desktop-file-validate 时做静态校验（缺失不致命）
  desktop_validate = find_program('desktop-file-validate', required: false)
  if desktop_validate.found()
    test('validate-desktop-file', desktop_validate, args: [desktop_file])
  endif
else
  message('data/org.texte.TextE.desktop.in 尚未就位（等待 WP-3）。')
endif

# --- AppStream 元数据 ------------------------------------------------------
# 说明：PLAN §5.2 只要求 desktop-file-validate；appstreamcli 校验更严格
# （要求长描述、launchable、homepage 等），会因 WP-3 的元数据完整度而波动，
# 故不注册为 meson test，改由 tests/integration/run-linux.sh 作为提示项调用。
if fs.exists('org.texte.TextE.metainfo.xml')
  install_data('org.texte.TextE.metainfo.xml',
    install_dir: get_option('datadir') / 'metainfo',
  )
else
  message('data/org.texte.TextE.metainfo.xml 尚未就位（等待 WP-3）。')
endif

# --- 图标 ------------------------------------------------------------------
if fs.exists('icons/org.texte.TextE.svg')
  install_data('icons/org.texte.TextE.svg',
    install_dir: get_option('datadir') / 'icons' / 'hicolor' / 'scalable' / 'apps',
  )
else
  message('data/icons/org.texte.TextE.svg 尚未就位（等待 WP-3）。')
endif
