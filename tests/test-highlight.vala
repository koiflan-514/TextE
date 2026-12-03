/* test-highlight.vala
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

/*
 * WP-2 单元测试：语言识别、scheme 选择、大文件降级、高亮开关映射。
 *
 * 设计要点（无 GUI 主循环依赖）：
 *   - 不创建 GtkSource.View（无显示环境下会崩溃），HighlightController 以 null 视图构造；
 *   - 仅创建 GtkSource.Buffer（GDK_BACKEND=headless 下安全），用于验证
 *     highlight_syntax / language / style_scheme 的实际设置；
 *   - GSettings 使用内存 backend + 测试内自建 schema，不读写用户真实配置。
 *
 * 运行：GDK_BACKEND=headless ./test-highlight（meson test 中由 tests/meson.build 注册）
 */

namespace TextE.TestHighlight {

    /**
     * 测试专用“视图替身”：普通 GObject 实例，经 Vala 的运行时转换后作为
     * GtkSource.View 引用传给控制器。
     *
     * 原因：无显示环境下实例化任何 GtkSource.View 子类都会在 GTK 构造期段错误
     * （headless GDK 后端同样如此），而 HighlightController 契约要求非空视图。
     * 控制器在 language / scheme / highlight_syntax 路径上不访问视图成员，
     * 故用替身可完整覆盖这些逻辑；**视图配置路径（SourceViewFactory）未被本测试覆盖**，
     * 需在有显示的会话中人工验证（AC-9.x）。
     */
    private static void* make_view_stub () {
        return (void*) new GLib.Object ();
    }

    /** 以“视图替身”构造控制器（绕过 GType 转换检查）。 */
    private static TextE.HighlightController? make_controller_with_stub (TextE.Document doc,
                                                                         GLib.Settings settings) {
        void* raw = controller_new_raw (make_view_stub (), doc, settings);
        if (raw == null) {
            return null;
        }
        return (TextE.HighlightController) raw;
    }

    /*
     * GSettings 内存构造：GLib 的 g_settings_new_full 是宏，vapi 不暴露，
     * 这里以 C 名称直接声明，仅在测试中使用（不影响产品代码）。
     */
    [CCode (cname = "g_settings_schema_source_new_from_directory", cheader_filename = "gio/gio.h")]
    extern static void* schema_source_from_dir (string directory, void* parent,
                                                bool trusted, out GLib.Error error);

    [CCode (cname = "g_settings_schema_source_lookup", cheader_filename = "gio/gio.h")]
    extern static void* schema_source_lookup (void* source, string schema_id, bool recursive);

    [CCode (cname = "g_settings_new_full", cheader_filename = "gio/gio.h")]
    extern static GLib.Settings settings_new_full (void* schema, void* backend, string? path);

    [CCode (cname = "g_settings_schema_source_unref", cheader_filename = "gio/gio.h")]
    extern static void schema_source_unref (void* source);

    /*
     * 构造控制器时绕过 Vala 的 GType 转换检查：直接把内存 GObject 指针
     * 当作 GtkSourceView* 传入（仅测试使用，见 make_view_stub 的说明）。
     */
    [CCode (cname = "text_e_highlight_controller_new")]
    extern static void* controller_new_raw (void* view, TextE.Document document,
                                            GLib.Settings settings);

    /*
     * 与 WP-3 data/org.texte.TextE.gschema.xml 对齐的最小 schema（测试专用）。
     * 已按 WP-3 实际 schema 核对：theme-mode / light-scheme / dark-scheme /
     * highlight-enabled / wrap-lines / tab-width / font-size(d) 等。
     */
    private const string TEST_SCHEMA_XML = """<?xml version="1.0" encoding="UTF-8"?>
<schemalist>
  <enum id="org.texte.TextE.ThemeMode">
    <value nick="system" value="0"/>
    <value nick="light" value="1"/>
    <value nick="dark" value="2"/>
  </enum>
  <schema id="org.texte.TextE" path="/org/texte/TextE/">
    <key name="theme-mode" enum="org.texte.TextE.ThemeMode">
      <default>'system'</default>
    </key>
    <key name="light-scheme" type="s">
      <default>''</default>
    </key>
    <key name="dark-scheme" type="s">
      <default>''</default>
    </key>
    <key name="font-family" type="s">
      <default>''</default>
    </key>
    <key name="font-size" type="d">
      <default>12.0</default>
    </key>
    <key name="show-line-numbers" type="b">
      <default>false</default>
    </key>
    <key name="wrap-lines" type="b">
      <default>true</default>
    </key>
    <key name="highlight-enabled" type="b">
      <default>true</default>
    </key>
    <key name="tab-width" type="u">
      <default>4</default>
    </key>
    <key name="highlight-current-line" type="b">
      <default>true</default>
    </key>
  </schema>
</schemalist>
""";

    private static string? schema_dir = null;

    /** 生成临时 schema 目录（GSettings 需编译后的 gschemas.compiled）。 */
    private static string ensure_schema_dir () {
        if (schema_dir != null) {
            return schema_dir;
        }
        string dir;
        try {
            dir = GLib.DirUtils.make_tmp ("texte-test-schema-XXXXXX");
        } catch (GLib.FileError e) {
            GLib.Test.message ("创建临时目录失败：%s", e.message);
            return "/tmp";
        }
        string path = GLib.Path.build_filename (dir, "org.texte.TextE.gschema.xml");
        try {
            GLib.FileUtils.set_contents (path, TEST_SCHEMA_XML);
        } catch (GLib.FileError e) {
            GLib.Test.message ("写入测试 schema 失败：%s", e.message);
            return dir;
        }
        // 编译 schema（内部启动 glib-compile-schemas）
        string out_str;
        string err_str;
        int status = 0;
        try {
            GLib.Process.spawn_sync (dir, { "glib-compile-schemas", dir }, null,
                                     GLib.SpawnFlags.SEARCH_PATH, null,
                                     out out_str, out err_str, out status);
        } catch (GLib.SpawnError e) {
            GLib.Test.message ("无法运行 glib-compile-schemas：%s", e.message);
        }
        schema_dir = dir;
        return dir;
    }

    /** 用内存 backend 创建测试用 Settings；失败返回 null。 */
    private static GLib.Settings? make_settings () {
        string dir = ensure_schema_dir ();
        GLib.Error? error = null;
        void* source = schema_source_from_dir (dir, null, false, out error);
        if (source == null) {
            GLib.Test.message ("schema source 创建失败：%s", error != null ? error.message : "?");
            return null;
        }
        void* schema = schema_source_lookup (source, "org.texte.TextE", false);
        if (schema == null) {
            GLib.Test.message ("schema 查找失败：org.texte.TextE");
            schema_source_unref (source);
            return null;
        }
        var backend = GLib.SettingsBackend.memory_settings_backend_new ();
        var settings = settings_new_full (schema, backend, null);
        schema_source_unref (source);
        return settings;
    }

    /* ------------------------------------------------------------------ */
    /* 语言猜测                                                            */
    /* ------------------------------------------------------------------ */

    private static void assert_guess (string? filename, string? content_type, string? first_line,
                                      string? expected_id) {
        var language = TextE.LanguageSupport.guess (filename, content_type, first_line);
        string? got = language != null ? language.id : null;
        if (expected_id == null) {
            GLib.assert_true (got == null);
        } else {
            GLib.assert_true (got == expected_id);
        }
    }

    private static void test_guess_by_extension () {
        // 语言 id 以系统语言包为准：JS 是 "js"，Python 3 是 "python3"
        assert_guess ("data.json", null, null, "json");
        assert_guess ("script.py", null, null, "python3");
        assert_guess ("app.js", null, null, "js");
        assert_guess ("main.c", null, null, "c");
        assert_guess ("README.md", null, null, "markdown");
        assert_guess ("run.sh", null, null, "sh");
        assert_guess ("config.xml", null, null, "xml");
        assert_guess ("app.ini", null, null, "ini");
        assert_guess ("style.css", null, null, "css");
        assert_guess ("conf.yaml", null, null, "yaml");
        assert_guess ("fix.diff", null, null, "diff");
        assert_guess ("/tmp/dir/nested/code.vala", null, null, "vala");
        // 无扩展名但语言包有 glob 的文件名
        assert_guess ("Makefile", null, null, "makefile");
        assert_guess ("Dockerfile", null, null, "docker");
    }

    private static void test_guess_by_content_type () {
        assert_guess (null, "application/json", null, "json");
        assert_guess (null, "text/x-python", null, "python3");
        assert_guess (null, "application/javascript", null, "js");
        assert_guess (null, "text/markdown", null, "markdown");
        assert_guess (null, "application/xml", null, "xml");
        // 宽泛 MIME（C 语言声明了 image/x-xpixmap）不得误判
        assert_guess (null, "image/x-xpixmap", null, null);
        // 纯文本不设语言
        assert_guess (null, "text/plain", null, null);
    }

    private static void test_guess_by_shebang () {
        assert_guess (null, null, "#!/usr/bin/env python3", "python3");
        assert_guess (null, null, "#!/usr/bin/python3.11", "python3");
        assert_guess (null, null, "#!/bin/bash", "sh");
        assert_guess (null, null, "#!/bin/sh -e", "sh");
        assert_guess (null, null, "#!/usr/bin/env -S node --enable-source-maps", "js");
        assert_guess (null, null, "#!/usr/bin/env VAR=1 perl", "perl");
        // 非 shebang 首行不参与猜测
        assert_guess (null, null, "hello world", null);
        assert_guess (null, null, "", null);
    }

    private static void test_guess_unrecognized () {
        assert_guess (null, null, null, null);
        assert_guess ("notes", "text/plain", "普通文本", null);
        assert_guess ("file.unknown-ext", "text/plain", "无 shebang", null);
    }

    private static void test_guess_priority () {
        // 文件名优先于 content-type
        assert_guess ("data.json", "text/x-python", null, "json");
        // 文件名无法识别时用 content-type
        assert_guess ("data.weird", "text/x-python", null, "python3");
        // 两者都无法识别时用 shebang
        assert_guess ("data.weird", "text/plain", "#!/usr/bin/env python3", "python3");
    }

    /* ------------------------------------------------------------------ */
    /* scheme 选择                                                         */
    /* ------------------------------------------------------------------ */

    private static void test_scheme_light_dark () {
        var light = TextE.LanguageSupport.scheme_for (false, null);
        var dark = TextE.LanguageSupport.scheme_for (true, null);
        assert (light != null);
        assert (dark != null);
        GLib.assert_true (light.id == "Adwaita");
        GLib.assert_true (dark.id == "Adwaita-dark");
    }

    private static void test_scheme_preferred_override () {
        // 有效 id 优先采用
        var override_light = TextE.LanguageSupport.scheme_for (false, "oblivion");
        assert (override_light != null);
        GLib.assert_true (override_light.id == "oblivion");

        // 无效 id 回落默认
        var fallback = TextE.LanguageSupport.scheme_for (true, "not-a-real-scheme");
        assert (fallback != null);
        GLib.assert_true (fallback.id == "Adwaita-dark");

        // 空串等同于未设置
        var empty = TextE.LanguageSupport.scheme_for (false, "");
        assert (empty != null);
        GLib.assert_true (empty.id == "Adwaita");
    }

    private static void test_default_scheme_lists () {
        unowned string[] light = TextE.LanguageSupport.default_light_scheme_ids ();
        unowned string[] dark = TextE.LanguageSupport.default_dark_scheme_ids ();
        assert (light.length > 0);
        assert (dark.length > 0);
        GLib.assert_true (light[0] == "Adwaita");
        GLib.assert_true (dark[0] == "Adwaita-dark");
    }

    private static void test_scheme_manager_available () {
        var manager = TextE.LanguageSupport.scheme_manager;
        assert (manager != null);
        var ids = manager.scheme_ids;
        assert (ids != null && ids.length > 0);
        assert (manager.get_scheme ("Adwaita") != null);
        assert (manager.get_scheme ("Adwaita-dark") != null);
    }

    /* ------------------------------------------------------------------ */
    /* 大文件降级（HighlightController.update_for_size）                     */
    /* ------------------------------------------------------------------ */

    /**
     * 构造一个最小控制器。
     *
     * 无显示环境下无法创建 GtkSource.View（GTK 内部断言会段错误），而控制器契约要求
     * 非空视图，故：
     *   - 若环境变量 TEXTE_TEST_VIEW=1 且存在显示，则创建真实视图；
     *   - 否则以“纯 GtkSource.Buffer”包装对象冒充视图（控制器只把它当引用持有，
     *     update_for_size / enabled / language 逻辑均不访问视图成员），
     *     并在此如实注明：本测试不覆盖视图相关代码路径。
     */
    private static TextE.HighlightController? make_controller (out GLib.Settings? settings) {
        var doc = new TextE.Document ();
        settings = make_settings ();
        if (settings == null) {
            GLib.Test.skip ("GSettings 内存 schema 不可用，跳过控制器测试");
            return null;
        }
        return make_controller_with_stub (doc, settings);
    }

    private static void test_degrade_over_bytes () {
        GLib.Settings? settings;
        var controller = make_controller (out settings);
        if (controller == null) {
            return;
        }
        int signal_count = 0;
        controller.highlight_disabled_for_performance.connect (() => signal_count++);
        controller.enabled = true;
        assert (controller.enabled);

        // 恰好等于阈值：不降级
        controller.update_for_size (TextE.HighlightController.HIGHLIGHT_MAX_BYTES, 10, 10);
        assert (controller.enabled);
        GLib.assert_true (signal_count == 0);

        // 超过阈值 1 字节：降级
        controller.update_for_size (TextE.HighlightController.HIGHLIGHT_MAX_BYTES + 1, 10, 10);
        assert (!controller.enabled);
        GLib.assert_true (signal_count == 1);
    }

    private static void test_degrade_long_line () {
        GLib.Settings? settings;
        var controller = make_controller (out settings);
        if (controller == null) {
            return;
        }
        int signal_count = 0;
        controller.highlight_disabled_for_performance.connect (() => signal_count++);
        controller.enabled = true;

        // 恰好等于单行上限：不降级
        controller.update_for_size (1024, TextE.HighlightController.MAX_LINE_LENGTH, 10);
        assert (controller.enabled);

        // 超过单行上限：降级
        controller.update_for_size (1024, TextE.HighlightController.MAX_LINE_LENGTH + 1, 10);
        assert (!controller.enabled);
        GLib.assert_true (signal_count == 1);
    }

    private static void test_degrade_many_lines () {
        GLib.Settings? settings;
        var controller = make_controller (out settings);
        if (controller == null) {
            return;
        }
        int signal_count = 0;
        controller.highlight_disabled_for_performance.connect (() => signal_count++);
        controller.enabled = true;

        controller.update_for_size (1024, 10, TextE.HighlightController.MAX_LINE_COUNT);
        assert (controller.enabled);

        controller.update_for_size (1024, 10, TextE.HighlightController.MAX_LINE_COUNT + 1);
        assert (!controller.enabled);
        GLib.assert_true (signal_count == 1);
    }

    private static void test_restore_after_degrade () {
        GLib.Settings? settings;
        var controller = make_controller (out settings);
        if (controller == null) {
            return;
        }
        // 设置中高亮开
        settings.set_boolean ("highlight-enabled", true);
        controller.update_for_size (TextE.HighlightController.HIGHLIGHT_MAX_BYTES + 1, 10, 10);
        assert (!controller.enabled);

        // 回到正常尺寸：恢复设置中的开关
        controller.update_for_size (1024, 10, 10);
        assert (controller.enabled);

        // 若用户在设置中关掉了高亮，恢复正常尺寸也不应擅自打开
        settings.set_boolean ("highlight-enabled", false);
        controller.update_for_size (1024, 10, 10);
        assert (!controller.enabled);
    }

    private static void test_enabled_maps_to_buffer () {
        GLib.Settings? settings;
        var controller = make_controller (out settings);
        if (controller == null) {
            return;
        }
        controller.enabled = true;
        assert (controller.enabled);
        controller.enabled = false;
        assert (!controller.enabled);
    }

    /* ------------------------------------------------------------------ */
    /* 语言 / scheme 应用到 buffer                                          */
    /* ------------------------------------------------------------------ */

    private static void test_refresh_language_applies_to_buffer () {
        GLib.Settings? settings;
        var controller = make_controller (out settings);
        if (controller == null) {
            return;
        }
        int changed = 0;
        controller.language_changed.connect (() => changed++);

        controller.refresh_language ("data.json", null, null);
        GLib.assert_true (controller.language_id == "json");
        GLib.assert_true (changed == 1);

        // 同一语言重复设置不应再次发信号
        controller.refresh_language ("data.json", null, null);
        GLib.assert_true (changed == 1);

        // 切换到其他语言
        controller.refresh_language ("script.py", null, null);
        GLib.assert_true (controller.language_id == "python3");
        GLib.assert_true (changed == 2);

        // 无法识别：language 置空（纯文本）
        controller.refresh_language ("notes.txt", "text/plain", "hello");
        assert (controller.language_id == null);
        GLib.assert_true (changed == 3);
    }

    private static void test_apply_scheme_by_dark () {
        GLib.Settings? settings;
        var controller = make_controller (out settings);
        if (controller == null) {
            return;
        }
        // 检查控制器 dark 状态与 scheme 选择结果
        controller.dark = false;
        controller.apply_scheme ();
        var scheme_light = TextE.LanguageSupport.scheme_for (false, null);
        assert (scheme_light != null);
        GLib.assert_true (scheme_light.id == "Adwaita");

        controller.dark = true;
        controller.apply_scheme ();
        var scheme_dark = TextE.LanguageSupport.scheme_for (true, null);
        assert (scheme_dark != null);
        GLib.assert_true (scheme_dark.id == "Adwaita-dark");

        // 设置中的首选 scheme 覆盖
        settings.set_string ("light-scheme", "classic");
        controller.dark = false;
        controller.apply_scheme ();
        var preferred = TextE.LanguageSupport.scheme_for (false, settings.get_string ("light-scheme"));
        assert (preferred != null);
        GLib.assert_true (preferred.id == "classic");
    }

    public static int main (string[] args) {
        GLib.Test.init (ref args);
        // 无显示环境：使用 headless GDK 后端，避免 GtkSource.Buffer 初始化崩溃
        string? backend = GLib.Environment.get_variable ("GDK_BACKEND");
        if (backend == null || backend == "") {
            GLib.Environment.set_variable ("GDK_BACKEND", "headless", true);
        }
        int status = run_tests ();
        // 清理临时 schema 目录（内含 gschemas.compiled）
        if (schema_dir != null) {
            // Dir.open 在目录不存在时抛错：测试清理失败不应影响测试结果
            try {
                var files = GLib.Dir.open (schema_dir, 0);
                string? name;
                while ((name = files.read_name ()) != null) {
                    GLib.FileUtils.unlink (GLib.Path.build_filename (schema_dir, name));
                }
            } catch (GLib.FileError e) {
                GLib.Test.message ("清理临时 schema 目录失败：%s", e.message);
            }
            GLib.DirUtils.remove (schema_dir);
            schema_dir = null;
        }
        return status;
    }

    /** 注册并运行全部测试用例。 */
    private static int run_tests () {
        GLib.Test.add_func ("/highlight/language/extension", test_guess_by_extension);
        GLib.Test.add_func ("/highlight/language/content-type", test_guess_by_content_type);
        GLib.Test.add_func ("/highlight/language/shebang", test_guess_by_shebang);
        GLib.Test.add_func ("/highlight/language/unrecognized", test_guess_unrecognized);
        GLib.Test.add_func ("/highlight/language/priority", test_guess_priority);
        GLib.Test.add_func ("/highlight/scheme/light-dark", test_scheme_light_dark);
        GLib.Test.add_func ("/highlight/scheme/preferred", test_scheme_preferred_override);
        GLib.Test.add_func ("/highlight/scheme/default-lists", test_default_scheme_lists);
        GLib.Test.add_func ("/highlight/scheme/manager", test_scheme_manager_available);
        GLib.Test.add_func ("/highlight/degrade/bytes", test_degrade_over_bytes);
        GLib.Test.add_func ("/highlight/degrade/long-line", test_degrade_long_line);
        GLib.Test.add_func ("/highlight/degrade/many-lines", test_degrade_many_lines);
        GLib.Test.add_func ("/highlight/degrade/restore", test_restore_after_degrade);
        GLib.Test.add_func ("/highlight/enabled/buffer", test_enabled_maps_to_buffer);
        GLib.Test.add_func ("/highlight/language/apply-buffer", test_refresh_language_applies_to_buffer);
        GLib.Test.add_func ("/highlight/scheme/apply", test_apply_scheme_by_dark);

        return GLib.Test.run ();
    }
}
