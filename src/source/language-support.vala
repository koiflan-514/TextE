/* language-support.vala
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
     * 语言识别与配色方案（scheme）选择的静态工具集（WP-2）。
     *
     * 边界：本类只做“识别 + 选择”，不接触文件 IO；文件加载/编码/二进制判定
     * 全部由自建层（WP-1）负责。这里绝不使用 GtkSource.FileLoader / Encoding。
     */
    public class LanguageSupport : GLib.Object {

        /**
         * GtkSourceView5 的全局语言管理器（随发行版提供约 180 种 language-specs）。
         * 注意：语言 id 以系统语言包为准，例如 JavaScript 的 id 是 "js"，
         * Python 3 的 id 是 "python3"，而不是 "javascript" / "python"。
         */
        public static GtkSource.LanguageManager language_manager {
            get { return GtkSource.LanguageManager.get_default (); }
        }

        /** GtkSourceView5 的全局样式方案管理器（发行版内置约 13 套 scheme）。 */
        public static GtkSource.StyleSchemeManager scheme_manager {
            get { return GtkSource.StyleSchemeManager.get_default (); }
        }

        /** shebang 中解释器（去掉版本号/路径）到语言 id 的映射表："解释器=语言id"，以 ';' 分隔。 */
        private const string SHEBANG_ALIASES =
            "python=python3;python3=python3;python2=python;pypy=python3;" +
            "sh=sh;bash=sh;dash=sh;zsh=sh;ksh=sh;fish=fish;" +
            "perl=perl;ruby=ruby;node=js;nodejs=js;deno=typescript;bun=js;" +
            "php=php;lua=lua;tclsh=tcl;wish=tcl;awk=awk;gawk=awk;sed=sh;" +
            "r=r;Rscript=r;julia=julia;runhaskell=haskell;runghc=haskell";

        /**
         * 已知“宽泛/易误报”的 MIME 条目：某语言 spec 声明了这些 MIME，但它们
         * 不足以唯一标识该语言（例如 C 语言声明了 image/x-xpixmap）。
         * 走 MIME 猜测时，命中这些语言且文件名无扩展名，仍视为未识别，避免误着色。
         */
        private const string AMBIGUOUS_MIME_ALIASES = "image/x-xpixmap";

        /** 宽泛 MIME 列表（按 ';' 分隔，便于判断）。 */
        private static GLib.HashTable<string, bool>? ambiguous_mimes = null;

        /**
         * 依据文件名扩展名 + content-type + 首行 shebang 三路猜测语言。
         *
         * 猜测优先级：
         *   1. 文件名（LanguageManager 按 glob 匹配，能识别 Makefile/Dockerfile 等无扩展名文件）；
         *   2. content-type（MIME，如 text/x-python）；
         *   3. 首行 shebang（如 "#!/usr/bin/env python3"）。
         * 任一路命中即返回；全部失败返回 null（调用方应退化为纯文本显示）。
         *
         * 注意：MIME 路径只在扩展名失败后尝试，因为部分 language-spec 的 MIME 表
         * 存在宽泛条目（例如 C 语言声明了 image/x-xpixmap），先试扩展名可降低误报。
         *
         * @param filename     文件名或路径（可为 null）
         * @param content_type MIME 类型（可为 null）
         * @param first_line   文件首行（可为 null）
         * @return 命中的 GtkSource.Language，无法识别时返回 null
         */
        public static GtkSource.Language? guess (string? filename,
                                                 string? content_type,
                                                 string? first_line) {
            // 第一路：文件名扩展名 / glob
            if (filename != null && filename != "") {
                // LanguageManager.guess_language 只做 basename 级 glob 匹配，
                // 传入完整路径时同样有效（其内部按文件名校验 glob）。
                var by_name = language_manager.guess_language (filename, null);
                if (by_name != null) {
                    return by_name;
                }

                // guess_language 对无扩展名文件（如 Makefile / Dockerfile / meson.build）
                // 覆盖不完整，这里再按各语言的 glob 显式匹配一次。
                var by_glob = match_glob (filename);
                if (by_glob != null) {
                    return by_glob;
                }
            }

            // 第二路：content-type
            if (content_type != null && content_type != "") {
                var by_mime = language_manager.guess_language (null, content_type);
                // 若命中的语言依赖的是宽泛 MIME（如 C 的 image/x-xpixmap），不予采信
                if (by_mime != null && !is_ambiguous_mime_match (by_mime, content_type)) {
                    return by_mime;
                }
            }

            // 第三路：首行 shebang
            if (first_line != null && first_line != "") {
                var by_shebang = guess_from_shebang (first_line);
                if (by_shebang != null) {
                    return by_shebang;
                }
            }

            return null;
        }

        /**
         * 浅色/深色 scheme 选择；preferred_id 可覆盖（来自 GSettings）。
         *
         * @param dark         是否使用深色 scheme
         * @param preferred_id 首选 scheme id；为 null/空/无效时回落到默认列表
         * @return 选中的 scheme；极端情况下（系统无任何 scheme）返回 null
         */
        public static GtkSource.StyleScheme? scheme_for (bool dark, string? preferred_id) {
            var manager = scheme_manager;

            // 1. 用户首选（仅当确实存在时才采用）
            if (preferred_id != null && preferred_id != "") {
                var preferred = manager.get_scheme (preferred_id);
                if (preferred != null) {
                    return preferred;
                }
            }

            // 2. 默认列表依次尝试
            unowned string[] ids = dark ? default_dark_scheme_ids () : default_light_scheme_ids ();
            foreach (unowned string id in ids) {
                var scheme = manager.get_scheme (id);
                if (scheme != null) {
                    return scheme;
                }
            }

            // 3. 兜底：取系统任意一套（优先按名称猜测亮/暗）
            var all = manager.scheme_ids;
            if (all != null) {
                foreach (unowned string id in all) {
                    string lowered = id.down ();
                    bool is_dark = lowered.contains ("dark") || lowered.contains ("oblivion");
                    if (is_dark == dark) {
                        var scheme = manager.get_scheme (id);
                        if (scheme != null) {
                            return scheme;
                        }
                    }
                }
                if (all.length > 0) {
                    return manager.get_scheme (all[0]);
                }
            }

            return null;
        }

        /**
         * 默认浅色 scheme 候选（按优先级）。首选 Adwaita，与纯 GTK4 的 Adwaita 主题对齐。
         * @return 以 NULL 结尾的数组（调用方不得修改）
         */
        public static unowned string[] default_light_scheme_ids () {
            if (light_ids == null) {
                light_ids = build_id_array (LIGHT_IDS);
            }
            return light_ids;
        }

        /**
         * 默认深色 scheme 候选（按优先级）。首选 Adwaita-dark。
         * @return 以 NULL 结尾的静态数组
         */
        public static unowned string[] default_dark_scheme_ids () {
            if (dark_ids == null) {
                dark_ids = build_id_array (DARK_IDS);
            }
            return dark_ids;
        }

        /** 把 "a;b;c" 形式转为以 NULL 结尾的数组（首次调用时构建并缓存）。 */
        private static string[] build_id_array (string spec) {
            string[] items = spec.split (";");
            string[] result = new string[items.length + 1];
            for (int i = 0; i < items.length; i++) {
                result[i] = items[i];
            }
            result[items.length] = null;
            return result;
        }

        private const string LIGHT_IDS = "Adwaita;classic;solarized-light;kate;tango;cobalt-light";
        private const string DARK_IDS = "Adwaita-dark;oblivion;kate-dark;solarized-dark;cobalt;classic-dark";

        private static string[]? light_ids = null;
        private static string[]? dark_ids = null;

        /**
         * 从 shebang 行猜测语言。
         * 支持 "#!/usr/bin/env python3"、"#!/usr/bin/env -S python3 -u"、"#!/bin/bash"、
         * "#!/usr/bin/python3.11" 等常见写法。
         */
        private static GtkSource.Language? guess_from_shebang (string line) {
            string trimmed = line.strip ();
            if (!trimmed.has_prefix ("#!")) {
                return null;
            }

            string rest = trimmed.substring (2).strip ();
            string[] tokens = rest.split_set (" \t");
            if (tokens.length == 0 || tokens[0] == "") {
                return null;
            }

            // 取解释器的 basename（去掉目录）
            string interp = GLib.Path.get_basename (tokens[0]);

            if (interp == "env") {
                // env 形式：跳过选项（如 -S、VAR=value），取第一个非选项参数
                bool found = false;
                for (int i = 1; i < tokens.length; i++) {
                    string tok = tokens[i];
                    if (tok == "" || tok.has_prefix ("-") || tok.contains ("=")) {
                        continue;
                    }
                    interp = GLib.Path.get_basename (tok);
                    found = true;
                    break;
                }
                if (!found) {
                    return null;
                }
            }

            // 去掉版本后缀：python3.11 -> python3，bash5 -> bash
            string normalized = strip_version_suffix (interp);
            string? lang_id = null;
            foreach (unowned string item in SHEBANG_ALIASES.split (";")) {
                string[] kv = item.split ("=", 2);
                string k = kv[0];
                if (kv.length == 2 && (k == normalized || k == interp)) {
                    lang_id = kv[1];
                    break;
                }
            }
            if (lang_id != null) {
                var language = language_manager.get_language (lang_id);
                if (language != null) {
                    return language;
                }
            }

            // 别名表里映射到的 id 不存在时，用原始名字再试一次
            return language_manager.get_language (interp);
        }

        /** 判断某次 MIME 猜测是否只命中了宽泛 MIME（若是则不可信）。 */
        private static bool is_ambiguous_mime_match (GtkSource.Language language, string content_type) {
            if (ambiguous_mimes == null) {
                ambiguous_mimes = new GLib.HashTable<string, bool> (str_hash, str_equal);
                foreach (unowned string item in AMBIGUOUS_MIME_ALIASES.split (";")) {
                    if (item != "") {
                        ambiguous_mimes.insert (item, true);
                    }
                }
            }
            // content_type 本身不在宽泛列表中 -> 可信
            return ambiguous_mimes.contains (content_type);
        }

        /**
         * 按语言 glob 表匹配文件名（仅取 basename）。
         * 支持 * / ? 通配与 [...] 字符类（如 [Mm]akefile）。
         * 若多个语言同时命中，优先返回 glob 更“具体”（不含通配符）者。
         */
        private static GtkSource.Language? match_glob (string filename) {
            string basename = GLib.Path.get_basename (filename);
            GtkSource.Language? best = null;
            int best_score = -1;

            var ids = language_manager.language_ids;
            if (ids == null) {
                return null;
            }
            foreach (unowned string id in ids) {
                var language = language_manager.get_language (id);
                if (language == null || language.get_hidden ()) {
                    continue;
                }
                var globs = language.get_globs ();
                if (globs == null) {
                    continue;
                }
                foreach (unowned string glob in globs) {
                    if (glob == null || glob == "") {
                        continue;
                    }
                    if (!glob_match (glob, basename)) {
                        continue;
                    }
                    int score = glob.contains ("*") || glob.contains ("?") || glob.contains ("[")
                        ? 0 : 10;
                    if (score > best_score) {
                        best_score = score;
                        best = language;
                    }
                }
            }
            return best;
        }

        /**
         * 极简 glob 匹配：仅支持 * ? 与 [...]（不依赖 GLib.PatternSpec 以避免编译期依赖差异）。
         * 足够覆盖 GtkSourceView 语言包中的文件名 glob 写法。
         */
        private static bool glob_match (string pattern, string text) {
            int plen = pattern.length;
            int tlen = text.length;
            int p = 0;
            int t = 0;
            int star_p = -1;
            int star_t = -1;

            while (t < tlen) {
                bool matched = false;
                int consumed = 1;
                if (p < plen) {
                    unichar pc = pattern.get_char (p);
                    unichar tc = text.get_char (t);
                    if (pc == '*') {
                        star_p = p;
                        star_t = t;
                        p += 1;
                        continue;
                    }
                    if (pc == '?' || pc == tc) {
                        matched = true;
                    } else if (pc == '[') {
                        int close = pattern.index_of ("]", p + 1);
                        if (close > p + 1) {
                            string cls = pattern.substring (p + 1, close - p - 1);
                            if (class_contains (cls, tc)) {
                                matched = true;
                                consumed = close - p + 1;
                            }
                        }
                    }
                    if (matched) {
                        p += consumed;
                        t += text_char_len (tc);
                        continue;
                    }
                }
                if (star_p >= 0) {
                    // 回溯：* 多吞一个字符
                    p = star_p + 1;
                    unichar sc = text.get_char (star_t);
                    star_t += text_char_len (sc);
                    t = star_t;
                    continue;
                }
                return false;
            }

            while (p < plen && pattern.get_char (p) == '*') {
                p++;
            }
            return p == plen;
        }

        /** 判断字符类 [...] 内容是否包含某字符（支持 a-z 区间与开头的 ! / ^ 取反）。 */
        private static bool class_contains (string cls, unichar c) {
            int clen = cls.length;
            bool negate = false;
            int i = 0;
            if (clen > 0 && (cls.get_char (0) == '!' || cls.get_char (0) == '^')) {
                negate = true;
                i = 1;
            }
            bool found = false;
            while (i < clen) {
                unichar lo = cls.get_char (i);
                int lo_len = text_char_len (lo);
                int dash = i + lo_len;
                if (dash + 1 < clen && cls.get_char (dash) == '-' && cls.get_char (dash + 1) != ']') {
                    unichar hi = cls.get_char (dash + 1);
                    if (c >= lo && c <= hi) {
                        found = true;
                    }
                    i = dash + 1 + text_char_len (hi);
                } else {
                    if (c == lo) {
                        found = true;
                    }
                    i = dash;
                }
            }
            return negate ? !found : found;
        }

        /** UTF-8 字符占用字节数（不依赖 unichar.to_utf8 的变长参数形式）。 */
        private static int text_char_len (unichar c) {
            if (c < 0x80) {
                return 1;
            }
            if (c < 0x800) {
                return 2;
            }
            if (c < 0x10000) {
                return 3;
            }
            return 4;
        }

        /** 去掉名字末尾的版本号后缀（数字和点），例如 python3.11 -> python3。 */
        private static string strip_version_suffix (string name) {
            int end = name.length;
            while (end > 0) {
                unichar c = name.get_char (end - 1);
                if (c >= '0' && c <= '9') {
                    end--;
                    continue;
                }
                if (c == '.') {
                    end--;
                    continue;
                }
                break;
            }
            if (end == 0) {
                return name;
            }
            return name.substring (0, end);
        }

    }
}
