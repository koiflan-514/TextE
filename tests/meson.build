# tests/meson.build —— 单元测试注册
# Copyright (C) 2026 TextE contributors
# SPDX-License-Identifier: GPL-3.0-or-later
#
# 测试框架：GLib.Test（CONVENTIONS §6.1），Vala 编写，meson test 注册。
# 测试源由 WP-1/WP-2 提供；本文件仅负责链接与注册，缺源时跳过并提示。
# 运行：meson test -C build --print-errorlogs
#
# 说明：测试可执行文件直接与业务源一起编译（而非链接静态库），
# 这样避免 Vala 生成头文件/命名空间跨目标引用问题，也保持“每个测试独立可跑”。

test_env = environment()
# GSettings schema 由 build/data 生成；测试里 new GLib.Settings 时需要。
test_env.set('GSETTINGS_SCHEMA_DIR', meson.project_build_root() / 'data')
# 让测试内的相对路径（tests/data/...）稳定指向源码目录。
test_env.set('TEXTE_TEST_DATA_DIR', meson.current_source_dir() / 'data')

# --- 纯逻辑测试（WP-1）：编码 / 二进制 / 转换 ---------------------------------
foreach t : [
    ['test-encoding', '编码检测：BOM、严格 UTF-8、CJK 样例、往返一致性'],
    ['test-binary',   '二进制判定：ELF/PNG/ZIP/随机/夹 NUL；UTF-16 不误判'],
    ['test-convert',  '编码转换：decode/encode 边界与失败字节统计'],
  ]
  name = t[0]
  src = name + '.vala'
  if fs.exists(src) and texte_wp1_complete
    test(name,
      executable(name, [src] + texte_core_sources, dependencies: texte_deps),
      env: test_env,
      suite: 'unit',
    )
  else
    message('跳过 @0@：源文件或 WP-1 依赖尚未就位。'.format(name))
  endif
endforeach

# --- 高亮测试（WP-2）：语言识别 / scheme / 降级 ------------------------------
if fs.exists('test-highlight.vala') and texte_wp2_complete and texte_wp1_complete
  test('test-highlight',
    executable('test-highlight',
      ['test-highlight.vala'] + texte_highlight_sources,
      dependencies: texte_deps,
    ),
    env: test_env,
    suite: 'unit',
  )
else
  message('跳过 test-highlight：源文件或 WP-1/WP-2 依赖尚未就位。')
endif

# --- 文档型测试说明（非可执行）---------------------------------------------
# tests/test-ui-smoke.md 由 WP-3 提供，属于人工/脚本冒烟清单，不注册为 meson test。
if fs.exists('test-ui-smoke.md')
  message('已发现 WP-3 的 tests/test-ui-smoke.md（人工冒烟清单，见 tests/integration/README.md）。')
endif
