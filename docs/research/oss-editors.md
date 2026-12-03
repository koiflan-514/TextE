# TextE 开源文本编辑器调研报告

> 调研对象：TextE（GPLv3 · GTK4 + Vala · 轻量记事本 · Linux/Wayland + Windows 10+）
> 调研日期：2026-12
> 调研方法：GNOME GitLab / GitHub / Xfce GitLab 源码与 NEWS 直读 + 官方文档 + 发行版打包元数据 + 社区讨论
> 说明：本报告只提供**设计思路与结论**，任何代码/资源的复用条件见第 7 节「许可证兼容性」。

---

## 0. 结论速览（TL;DR）

| # | 结论 | 依据 |
|---|---|---|
| 1 | **主控件选 GtkSourceView 5**，但把它的"文件加载器"当作**可选外层**；最关键的「二进制拒开 / 编码识别 / 大文件策略」建议 TextE **自己实现一层 `TextE.Document` / `TextE.FileLoader`**，把 GtkSourceFileLoader 当作转换后端之一 | GNOME Text Editor 完全依赖 GtkSourceFileLoader；它对二进制、非 UTF-8、超长行的处理一直是被用户抱怨的痛点（见 §1、§3） |
| 2 | **编码自动检测：BOM 优先 → UTF-8 严格校验 → uchardet 统计检测 → 候选编码逐个 iconv 尝试（计失败字节）→ 交给用户选**，这恰好是 gedit 团队 2016 年以来未完成的方案，2026 年仍在重写 | gedit bug #669448、Gedit Technology 2026-05 博客、GflsEncoding/GflsIconv API |
| 3 | **二进制判定借鉴 zlib `txtvsbin` 的白/灰/黑名单算法 + Perl `-B` 的 30% 比例 + GtkSourceView 的 "NUL 但有多字节字符则视为文本" 修正**，再叠加上 MIME 提示（`application/x-executable` 等黑名单），不必引入 libmagic | 见 §6 |
| 4 | **不做插件是对的**：gedit/Mousepad/elementary Code 的插件系统都证明了维护成本；Mousepad 官方定位"不是开发环境、不是花哨插件合集"，与 TextE 完全一致 | Mousepad 文档、Mousepad 0.5.9 才加插件骨架 |
| 5 | **大文件策略必须是"明确阈值 + 弹窗确认/拒绝"**，而不是"尽力打开"。GTK 的 `GtkTextView` 有硬伤：超长单行会卡死甚至 OOM（300KB 的压缩 JSON 即可冻结 GNOME Text Editor，2026 年仍可复现）；GtkSourceView 5.22/5.23 才补上可配置的 size / line-length / line-count 阈值与 `decide-policy` 信号 | 见 §1.6、§2.6 |
| 6 | **Windows 端**：GTK4 在 Windows 上是 Win32 原生后端（默认），MSYS2(UCRT64) 与 gvsbuild 都能提供 gtk4/gtksourceview5/vala；但 GTK4 的 Win32 **EGL/GL 渲染路径 4.20~4.24 存在回归**，建议在 Windows 上固定 `GSK_RENDERER=cairo` 或用稳定的 4.18 之前的搭配验证，并对 Wine 测试结果保持谨慎 | §8 |
| 7 | **许可证**：可以直接借用（链接/内嵌）的只有 **LGPL 库（GtkSourceView 5、libgedit-gfls、libuchardet）、MPL 代码、BSD 代码（libmagic 不打算用）**；GNOME Text Editor（GPLv3+）可以抄代码但要保留版权与 GPLv3 声明并整体 GPLv3；gedit / Mousepad / Leafpad 是 **GPLv2+**，**不能**直接把其代码并入 GPLv3-only 的 TextE（若 TextE 声明为 GPLv3-or-later 则 gedit/Mousepad 的"or later"部分代码可并入；Leafpad 是 GPLv2-only 的部分版本，严格不可并入）| §7 |

---

## 1. GNOME Text Editor（GNOME 42 起的默认编辑器）

### 1.1 基本信息

| 项 | 内容 |
|---|---|
| 仓库 | https://gitlab.gnome.org/GNOME/gnome-text-editor （GitHub 镜像是只读的） |
| 许可证 | **GPL-3.0-or-later**（`COPYING` 为 GPLv3；Debian `copyright` 显示 `Files: *` 为 GPL-3+；个别辅助文件为 LGPL-2.1+/LGPL-3+、`modelines/modeline-parser.*` 为 GPL-2+，appdata 为 CC0） |
| 语言 | C（GTK4 原文要求 C，Vala 版不存在） |
| 构建 | Meson + Ninja，GNOME SDK / Flatpak（`org.gnome.TextEditor.Devel.json`） |
| 依赖（README，2026 年主线） | GTK ≥ 4.15、GtkSourceView ≥ 5.10、libadwaita ≥ 1.6.0、libspelling ≥ 0.4.0、libeditorconfig |
| 定位 | "a simple text editor that focuses on session management"，明确**不求成为程序员编辑器**，**无插件** |

> 重要历史事实：它是 Christian Hergert 为验证 GTK4 + GtkSourceView 5 API 而写的测试应用，后来成为 GNOME 默认编辑器。它的"轻量/流畅"很大程度来自它在 C 层直接吃 GtkTextView/GtkSourceView 的性能优化。

### 1.2 架构组织（源码 `src/`）

按源码文件名与提交历史可还原的分层：

```
EditorApplication (GtkApplication)
 └─ EditorWindow (AdwApplicationWindow, 负责 AdwTabView/AdwTabBar、菜单、动作)
     └─ EditorPage (GtkWidget，单个 Tab 的"外壳"：滚动区 + GtkSourceView/GtkSourceMap + 页脚状态栏)
         ├─ EditorDocument (GtkSourceBuffer 子类：模型，持有 GFile/GtkSourceFile/编码/换行类型/草稿)
         │    ├─ EditorBufferMonitor (GFileMonitor：外部修改检测)
         │    ├─ EditorSpellChecker / EditorTextBufferSpellAdapter
         │    └─ draft 机制（未保存内容写入草稿文件）
         └─ EditorSourceView (GtkSourceView 子类：视图、搜索、行号、mini-map)
       其他：EditorOpenPopover、EditorPositionLabel、EditorSidebar（最近文件）…
```

要点（对 TextE 的映射）：

- **模型/视图分离**：`EditorDocument` 是 `GtkSourceBuffer` 子类，**持有文件状态**（`GtkSourceFile` 里有 location、encoding、newline-type、compression-type）；`EditorPage` 持有视图与 UI。
- **加载流程**（`src/editor-document.c`）：
  1. 并行 `g_file_query_info_async`（取 `standard::content-type`、size、mtime）与草稿存在性查询；
  2. 构造 `GtkSourceFile` + `GtkSourceFileLoader(loader)`，若用户手动指定编码，则 `gtk_source_file_loader_set_candidate_encodings()` **只放这一个**（即"强制编码"）；
  3. `gtk_source_file_loader_load_async()`，带 progress 回调；
  4. 加载完成后 `g_file_query_info_async` 取 content-type → `gtk_source_language_manager_guess_language(lm, filename, content_type)` → `gtk_source_buffer_set_language()`，并 `set_highlight_syntax(language != NULL)`（**没有语言就关闭高亮**）；
  5. 错误处理：`G_IO_ERROR_PERMISSION_DENIED` → 建议 "以管理员打开" 信息条；`load_failed` 状态单独记录。
- **保存流程**：`GtkSourceFileSaver.save_async()`；草稿路径（draft）与真实文件两套。保存时 `saver` 会按 `GtkSourceFile` 的 encoding/newline 写回。
- **"边输入边猜类型"**：当文件没有 location 且已输入到第 0 行含 `\n` 时，取开头 4095 个字符 + basename 调 `g_content_type_guess()` → `guess_language()`（因此新建空文件里输入 `#!/bin/sh` 也能自动识别）。这是**很轻、很值得借鉴**的做法。
- **会话管理**：`~/.local/share/org.gnome.TextEditor/session.gvariant` 存会话；未保存文档以 draft 形式落盘，重启恢复。

### 1.3 编码自动检测（关键）

GNOME Text Editor 自身**没有编码检测逻辑**，完全依赖 `GtkSourceFileLoader`（GtkSourceView 5）。我从 GtkSourceView 主线源码 `gtksourcebufferoutputstream.c` 读到的实际实现是：

- 首块数据（`count` 字节）进来时调用 `guess_encoding()`；
- 若候选列表为空 → 不猜；若候选列表只有 1 个 → `use_first = TRUE`（强制）；
- 否则**按候选列表逐个尝试**：
  - 若是 UTF-8 候选：用私有函数 `is_utf8_sample()` 判断；
  - 否则 `g_charset_converter_new("UTF-8", charset)` + 试转换（`try_convert`）；
  - 全部失败则 `GTK_SOURCE_FILE_LOADER_ERROR_ENCODING_AUTO_DETECTION_FAILED`；
- 默认候选来自 `gtk_source_encoding_get_default_candidates()`，即 **UTF-8、当前 locale、ISO-8859-15、UTF-16** 一类小集合。

`is_utf8_sample()` 的设计非常值得抄——它解开了"二进制"与"UTF-16 文本"的混淆：

```c
/* 逐个字符 g_utf8_get_char_validated：
 *   - 合法多字节字符 → has_multibyte = TRUE
 *   - NUL 字节 → has_nul = TRUE（跳过）
 *   - 非法 → 立即 FALSE
 * 结论：return !has_nul || has_multibyte; */
```

即：**纯 ASCII + 夹 NUL ⇒ 判为二进制；有 NUL 但也有合法多字节字符 ⇒ 判为文本**（因为 UTF-16LE 的 ASCII 字符必然产生 `xx 00`）。

**BOM**：GtkSourceView 的 loader 会把 BOM 吃掉/识别为 UTF-8/UTF-16/UTF-32（`GtkSourceFile` 会记录 encoding，保存时保留 BOM）。细节见 Mousepad 的独立实现（§3.3），其字节表可直接作为规范参考。

**已知问题**（这些正是 TextE 要避免的）：

- 只要首块不是合法 UTF-8，就报 `CONVERSION_FALLBACK`；GNOME Text Editor 对这类错误的提示是误导性的"I do not have permission"（Ubuntu bug #2020174，2023 年至今）。
- **不支持自定义编码**（作者 2021 年博文明确列出 "Custom file encodings" 在 "cannot do" 列表）；用户手动选编码只在"重新打开/另存为"里以 `candidate_encodings` 单元素方式生效。
- **无 uchardet**：gedit 团队 2015 年的 uchardet 补丁**从未**进入 GtkSourceView 主线（bug #669448 最终在 gedit 侧 gtef 实现但被放弃，2026 年 gedit 仍在重写）。

### 1.4 二进制文件判定

- GtkSourceView 的 loader **没有** "这是二进制" 的错误码。它能报的只有 `TOO_BIG`、`ENCODING_AUTO_DETECTION_FAILED`、`CONVERSION_FALLBACK`。
- 实际行为：任何能通过 UTF-8 校验的字节流都被当作文本；**含 NUL 但整体合法 UTF-8 的文件在旧版本中会被 `g_utf8_validate` 拒绝**（`g_utf8_validate` 规定 NUL 使返回 FALSE），GtkSourceView 5.23 才"improve UTF-8 detection and recovery for files containing NUL or invalid bytes (#388)"。
- 结果是用户能"打开"图片/二进制并且编辑器**卡死**，甚至**会话恢复后一直卡死**（Ask Ubuntu #1455074：需要手动删 `session.gvariant`）。这是 TextE **必须**避免的事故。

### 1.5 语法高亮方案

- GtkSourceView 5 的 `.lang`（Language Definition v2.0，XML，PCRE2 正则 + JIT）只负责**语法着色**：`<language id name version=_section>` 下分 `<metadata>`（含 `globs`、`mimetypes`）、`<styles>`、`<definitions>` 三块。
- 样式：`GtkSourceStyleScheme`，从 `Adwaita.xml` / `Adwaita-dark.xml` 等派生；GtkSourceView 5 起支持在样式中用 `#rgba()`。
- 语言识别：`GtkSourceLanguageManager.guess_language(filename, content_type)`，依据 `globs` + `mimetypes`；content-type 来自 `g_content_type_guess()`（GLib 内置，不依赖 libmagic）。
- **对 TextE 的"基本配色显示"**：最小可用集是"文本/无语言 + 3~5 种常用语言（Markdown、JSON、XML/HTML、C/脚本、配置文件）"，其余交给 GtkSourceView 系统里已安装的 language-specs（桌面发行版一般都带全量）。TextE 不必自己维护全量语言包。

### 1.6 大文件性能

- 2021 年博文明确："It doesn't protect you from trying to open really large files"。
- 已知案例：300KB **minified JSON（极长单行）** 在 2026-07 仍会让 GNOME Builder 与 GNOME Text Editor 冻结；GtkTextView 本身对超长行的排版是"结构性"难题（GNOME bug #157049：1992 个 tag 在 3 行文件上耗时 143s）。
- 最新改进（GtkSourceView 5.23 未发布 / 5.22 稳定）：
  - 5.22：拒绝非普通文件；`GtkSourceFileLoader:max-size` 默认 1 GiB；`TOO_BIG`；
  - 5.23：`max-size` + **`line-length-threshold`（默认 65536 字符）** + **`line-count-threshold`（默认 750,000 行）** + **`decide-policy` 信号**（应用可暂停加载、弹窗询问"继续打开？"），以及"增量高亮在超大文件/滚动时有界执行"、"语言规格异步准备 `gtk_source_language_prepare_async()`"。
- **TextE 可借鉴**：把"阈值 + 决策回调"作为第一等 API（`TextE.FileLimits`），而不是等 GtkSourceView 升级；GTK4/GSV 版本较旧时自己数行/数行宽。

---

## 2. gedit（经典 GTK 编辑器）

### 2.1 基本信息

| 项 | 内容 |
|---|---|
| 仓库 | https://gitlab.gnome.org/World/gedit/gedit （Gedit Technology 团队，Sébastien Wilmet） |
| 许可证 | **GPL-2.0-or-later**；核心库 `libgedit-tepl` / `libgedit-gfls` 为 **LGPL-3.0-or-later**，`libgedit-gtksourceview` 为 **LGPL-2.1-or-later**（与 GtkSourceView 同源分叉） |
| 技术栈 | **GTK 3**（至今未迁 GTK4）+ GtkSourceView 3/4 分叉 + Meson；C 为主，插件可用 Python |
| 最新 | 49.0（2026-01）、50.0（2026 年登陆 Microsoft Store，有 Windows 版） |
| 定位 | 通用编辑器 + **插件系统**（这正是 TextE 明确不做的） |

### 2.2 架构（libgedit 三层）

```
gedit (app, GtkApplication)
 ├─ 文档层：GeditDocument(GtkSourceBuffer) + GeditView(GtkSourceView) + GeditTab
 ├─ libgedit-tepl：Application/Window/TabGroup/MainWindow/MenuBar/FileChooser（"文本编辑器产品线"）
 ├─ libgedit-gtksourceview：GtkSourceBuffer/View/File/FileLoader/FileSaver/StyleScheme/Encoding/SearchContext…
 └─ libgedit-gfls：文件加载保存的"新底座"（GflsEncoding/GflsIconv/GflsEncodingConverter/GflsInputStream/GflsUtf8AutoConverter）
 + libpeas（插件框架：核心插件 2026 年起直接并入主模块）
```

- **两级关注点分离很清楚**：`GtkSourceFileLoader`（低层：字节流→iconv→GtkTextBuffer）与 `GflsLoaderConfig`（高层：大小限制、行宽限制、编码候选、错误策略）。TextE 可以参考这个分层。
- 保存：`GtkSourceFileSaver`，支持保留 BOM、换行类型、压缩类型。

### 2.3 编码检测（gedit 的真实做法与最新进展）

- gedit 长期依赖 `GtkSourceFileLoader` 的"候选编码逐个试"，默认 `['UTF-8','CURRENT','ISO-8859-15','UTF-16']`（`org.gnome.gedit.preferences.encodings auto-detected`），**不调用 uchardet**。
- 2015 年 Jehan 的 uchardet 补丁（bug #669448 附件）在 GtkSourceView 中试过，被拒；Sébastien Wilmet 在 gtef 里写了 `determine_encoding()`（**"先 uchardet，失败则候选逐个尝试、统计非法字节数、取最少者"**）但后续未完成。
- 2016 年 bug #669448 评论 61 列出 gedit 文件加载的三大难题，至今仍是 TextE 的核心需求：
  1. **编码**：通用文本编辑器不能只接受 UTF-8，文本文件在二进制层面可以是任何东西；
  2. **非法字符**：gedit 允许打开"指定/自动检测编码下含非法字符"的文档 → 文档实质上可以是任意二进制；
  3. **GtkTextView 的限制**：大文件（日志、数据库 dump）不支持，必须设内容大小上限（超限可截断加载）；**超长行会导致性能问题并冻结应用**。
- 2025-08 博客：重写 `GtkSourceEncoding` 为"可自由构造的 iconv 兼容 charset 字符串"——目的正是**为 uchardet 铺路**（uchardet 返回 iconv 名称，旧 API 只认识固定常量表）。
- 2026-05 博客：重写文档加载仍在进行；两个新发现的坑：
  - **iconv 即使目标为 UTF-8 也可能输出 NUL 字节**（`g_utf8_validate` 拒绝）；
  - **内存峰值**：至少曾出现"3 份完整内容同时存在"（原始块 + 转义块 + 写入 GtkTextBuffer 的块）。
- `GflsIconv` 文档中的经验总结非常值得抄进 TextE 的设计笔记：
  - **能用 `g_convert()` 就不用 iconv**；流式转换必须用 `g_iconv()`；
  - iconv 返回 `(size_t)-1` 时无法区分"输出缓冲满"和"有损转换"；`EILSEQ` 无法区分"源非法"与"目标不可表示"，且**拿不到坏序列长度**（实践中只能假设坏 1 字节再重试）；
  - iconv 实现平台差异大（Linux/BSD/Solaris 行为不同）——**Windows 上要用 win-iconv 或 GLib 自带的 iconv 实现**，注意 GBK/GB18030 的行为差异。

### 2.4 二进制判定

- gedit 的"不能编辑二进制文件"在历史上等价于"不能编辑含 NUL 字节的文件"（GTK 邮件列表 2008 年结论）。GtkTextView/GtkTextBuffer 的 C 字符串假设使 NUL 无法安全表示。
- bug #669448 评论中的计划："**更好的二进制文件检测**"被列为独立待办，但截至 2026 年未见明确实现。
- **结论**：没有现成可借鉴的"好实现"，TextE 必须自研（见 §6）。

### 2.5 语法高亮

- 与 GNOME Text Editor 同源（GtkSourceView 语言规格），但 gedit 用的是 **libgedit-gtksourceview** 的 299.x/300.x 分叉（GTK3 版本），`.lang` 格式互通（v2.0）。
- gedit 提供 "低亮" 样式与大量可选样式方案；插件可换。

### 2.6 大文件（2026 年实践）

- gedit 49.0：加载大文件显著加速（26MB 文件从 >10s 降到 <2s），**默认拒绝 ≥200MB 的文件**（`org.gnome.gedit.preferences.editor max-file-size` 可改），超长行仍会短暂冻结。
- **TextE 可借鉴**：明确的默认上限 + 可配置 + "超限拒绝并说明"，比"截断加载"对记事本用户更安全（截断保存会毁数据）。

---

## 3. Mousepad（Xfce 轻量记事本）

### 3.1 基本信息

| 项 | 内容 |
|---|---|
| 仓库 | https://gitlab.xfce.org/apps/mousepad （GitHub 镜像 `xfce-mirror/mousepad`） |
| 许可证 | **GPL-2.0-or-later** |
| 技术栈 | **GTK 3**（≥3.22）+ GLib + GtkSourceView 3/4 + 可选 gspell、libxfce4ui；Meson（0.6.4 起，0.7.0 移除 autotools）；C |
| 版本 | 0.7.0（2026-03-02）；0.6.5（2025-03-31） |
| 定位（官方原话） | "an easy-to-use and fast editor … **not a development environment or an editor with a huge bunch of plugins**"；愿意跟最新 GTK 特性提升依赖 |

> 这是**最贴近 TextE 的产品定位**：它不是 IDE，不堆插件，强调快速、易用。但它是 GTK3，架构偏老；TextE 要的是 GTK4 + 现代 HIG。

### 3.2 架构

```
MousepadApplication (GtkApplication)
 ├─ MousepadWindow (GtkNotebook + 菜单栏/工具栏)
 │   └─ MousepadDocument (一个 Tab：GtkSourceView + 搜索栏 + 状态栏)
 │       ├─ MousepadFile  ← 核心：GFile + GtkTextBuffer + encoding + line_ending + etag
 │       │                 + autosave 文件 + GFileMonitor
 │       └─ MousepadView (GtkSourceView 子类)
 ├─ MousepadEncoding / EncodingDialog   ← 编码枚举、BOM 读写、逐编码测试
 ├─ MousepadHistory（最近文件/会话）
 ├─ MousepadSettings（xfconf）
 └─ MousepadPlugin（可选插件骨架 + gspell 拼写）
```

**`MousepadFile` 是 TextE `TextE.Document` 最好的"文件职责清单"**：location、encoding、line_ending、etag、autosave、monitor、symlink 处理、只读状态。

### 3.3 编码检测（分层，非常清晰）

`mousepad_file_open()` 的顺序（源码读过）：

1. **BOM 检测**：`switch(bom[0])`，支持且**同时写回 BOM**：
   - `EF BB BF` → UTF-8
   - `FF FE 00 00` → UTF-32LE；`FF FE` → UTF-16LE
   - `00 00 FE FF` → UTF-32BE；`FE FF` → UTF-16BE
   - `2B 2F 76 38|39|2B|2F` → UTF-7（写回时按 UTF-8 处理）
   - **冲突处理**：若用户已显式设了非默认编码，弹窗确认"文件看起来是 X，要切换吗？"（`mousepad_dialogs_confirm_encoding`）。
2. 若编码非 UTF-8 → `g_convert(contents, len, "UTF-8", charset)`；失败 → `ERROR_CONVERTING_FAILED`。
3. `g_utf8_validate()`；失败时若 `make_valid` 允许 → `g_utf8_make_valid()`（**替换非法字节，不是拒绝**）；否则 `ERROR_ENCODING_NOT_VALID`。
4. **换行类型**：按第一个出现的 EOL 判定 Unix/DOS/Mac；插入时把 `\r` 规范化为 `\n`。
5. 编码候选表 `encoding_infos[]` 覆盖约 40 种编码（含 **GB18030 / GB2312 / GBK / HZ、BIG5 / BIG5-HKSCS / EUC-TW、EUC-JP / ISO-2022-JP / SHIFT_JIS、EUC-KR / ISO-2022-KR / JOHAB / UHC**），名称都直接用 iconv 名。
6. "编码测试对话框"：对文件内容**逐个编码 try `g_convert`**，能完整转换的列入"有效"列表，能部分转换的列入"部分有效"列表，默认/系统/历史编码优先显示——**这是给用户的手动兜底，而不是自动检测**。

> 注意：Mousepad **没有**自动检测（不是 uchardet，也不是启发式）——它用"默认编码（用户可设）→ 失败则让用户从所有能成功转换的编码里挑"。对 TextE 来说，这可以作为**最后一级兜底 UI** 的设计参考（包括"部分有效"的概念）。

### 3.4 二进制判定

- **没有专门的二进制检测**。文件被整读 `g_file_load_contents()`，然后按上面第 3 步 `g_utf8_validate` 判定；由于 `g_utf8_validate` 遇 NUL 返回 FALSE，**含 NUL 的文件**仅在 `make_valid` 为假时会报 `ERROR_ENCODING_NOT_VALID`（提示"Invalid byte sequence in conversion input"），并非"检测到二进制"。
- 对纯 ASCII 的二进制（如某些 .dat）可能"成功打开"乱码。
- 文件名含 NUL 等极端情况有历史 bug（0.6.x 多次修 trailing/truncation）。

### 3.5 语法高亮

- 用 GtkSourceView 3/4（无自定义语言集），并**通过 Xfce 主题/样式方案**提供配色；插件 gspell 做拼写。

### 3.6 大文件

- 无阈值、无流式：整文件读入 `gchar*` → `g_convert` → `gtk_text_buffer_insert`。大文件内存 = 原始 + 转换 + buffer 三份左右。
- 0.7.0 原文："file: Avoid unnecessary file browsing during loading for UNIX EOL"——细节优化，无结构性限制。
- 对 TextE 的教训：**Mousepad 的"简单"是以内存和卡顿为代价的**；TextE 要"轻量高性能"，必须在"简单实现"和"有界内存"之间取中间路线（§6.4）。

---

## 4. 其他轻量编辑器

### 4.1 elementary Code（`io.elementary.code`）

| 项 | 内容 |
|---|---|
| 仓库 | https://github.com/elementary/code ；GPL-3.0 |
| 技术栈 | **Vala** + Meson + **GTK3** + Granite + GtkSourceView 4 + libpeas（插件）+ libvte + libgit2-glib + editorconfig |
| 现状 | 8.3.x 仍为 GTK3；2025—2026 有 GTK4 / GtkSourceView 5 分支（`kaixoo/gtksourceview-5`、`jeremypw/gtk4`）但**未合入主线** |
| 定位 | 面向开发者的编辑器（项目树、Git、终端、符号导航）→ **与 TextE 定位相反** |

**对 TextE 的价值，只有一点且非常重要**：它是**"Vala + GtkSourceView + GTK 大版本迁移"的第一手样本**。查看其 GTK4 分支的提交可以看到 Vala 侧 `.vapi` 与 `GtkSource.Buffer/View` 5.0 API 的所有坑（`GtkSourceCompletion` 改为异步 `GListModel`、`GutterRenderer` 变 widget）。但**不要抄它的产品结构**（项目/插件/终端，全部超出 TextE 范围）。

### 4.2 Notepadqq

| 项 | 内容 |
|---|---|
| 仓库 | https://github.com/notepadqq/notepadqq ；**GPL-3.0** |
| 技术栈 | C++ / Qt6（2.1.0，2026-07 完成 Qt6+CMake 迁移）+ **QtWebEngine/WebSockets**；**libuchardet** 做编码检测 |
| 现状 | 作者长期"not actively maintained"，2026-04 表示愿意接纳共同维护者；Debian 2026-10 已从 testing 移除；打包测试失败 |
| 定位 | "Notepad++ for Linux"，面向开发者（语法高亮、正则、插件、多视图） |

**可借鉴**：
- **编码检测用 uchardet 是它的默认配置**（CMake 依赖 `libuchardet-dev`），且发布说明里有 "prefer UTF-8 codec in case of ambiguity"——**检测结果模糊时优先 UTF-8**，这是 TextE 应当遵循的 tie-break 规则。
- 它是**反例**：把 QtWebEngine 带进一个"记事本"导致包体积/启动/内存全线上涨。TextE 绝不应引入 Web 引擎。
- 许可证 GPL-3.0（`COPYING`）与 TextE 兼容，但 Qt 侧的 C++ 代码对 Vala 项目价值有限。

### 4.3 Leafpad（历史参照）

| 项 | 内容 |
|---|---|
| 仓库 | https://github.com/tarot231/leafpad ；GPL-2.0（README/COPYING 为 v2；部分发行版标注 v2-or-later，**要按 v2-only 谨慎对待**） |
| 技术栈 | C + **GTK2**；Autotools；91KB 级安装体积 |
| 定位 | 原版"Linux 记事本"：单文档窗口（SDI）、无工具栏；"Auto codeset detection (UTF-8 and some codesets)" |
| 现状 | 2010 后停更（2022 有 0.8.19 社区补丁）；被 Debian/Ubuntu 移除；**Mousepad 由它分叉而来，但 2012 年 0.3.0 已完全重写** |

**可借鉴**：
- **SDI（每文档一窗口）还是 Notebook（标签页）**：Leafpad/Mousepad 都选了标签页（Mousepad）；Windows 11 记事本 2023 起也加了标签页。→ TextE 用 `Adw.TabView` 更符合 2026 用户预期。
- **启动速度**：Leafpad 的核心卖点是"starts up quickly"。TextE 应在启动路径里**不做任何文件系统扫描**（不加载最近文件缩略图、不预读 session 到 UI 线程）。

### 4.4 其他可选参照（简要）

| 项目 | 栈 / 许可证 | 对 TextE 的意义 |
|---|---|---|
| **Geany** | C + GTK3 + Scintilla，GPL-2+ | 用 Scintilla 而非 GtkSourceView；性能与大文件处理成熟。**架构思路可看**（prospect：Scintilla 的增量式 document/view 分离比 GtkTextBuffer 更抗大文件） |
| **FeatherPad** | C++/Qt，GPL-3.0 | 轻量、无依赖、标签页、**大文件模式**（关闭语法高亮以自保）——TextE 可直接采用"大文件自动关高亮"策略 |
| **KWrite/Kate (KDE)** | C++/Qt + KSyntaxHighlighting，LGPL | KSyntaxHighlighting 是独立高亮库，但 Qt 依赖，Vala 项目不用 |
| **l3afpad** | C + GTK3，Leafpad 的 GTK3 分支，GPL-2 | 极小体量 GTK3 记事本，**UI 结构最简单**，可作为视觉/交互参照 |
| **Notepad++ (Scintilla)** | C++/Win32，GPL-3.0 | Windows 端"记事本替代"事实标准；其**编码/换行/二进制的用户心理模型**（状态栏显式显示编码、换行、列/行）最值得 CN 用户借鉴 |

---

## 5. Windows 原生记事本（Notepad）的交互范式

> 用户定位是"记事本"，目标平台含 Windows 10+。Windows 11 记事本在过去 4 年经历了"从极简到功能膨胀"的完整演化，它是最重要的**交互范式参照**（也是反面教材）。

### 5.1 演化时间线（官方 Insider 博客 + 二手汇总）

| 版本 | 时间 | 新增 |
|---|---|---|
| Win11 重设计 | 2021-12 | 暗色模式、新设置页、新查找替换、多级撤销 |
| 11.2204/2205 | 2022-06 | ARM64 原生构建；**超大文件滚动与替换加速**、屏幕阅读器改进 |
| 11.2212.33 | 2023-01 | **标签页**、拖出标签成新窗口、打开文件可选"新标签/新窗口" |
| 11.2307.22 | 2023-08 | **会话状态自动保存**（恢复标签与未保存编辑） |
| 11.2401.25 | 2024-02 | Explain with Copilot |
| 11.2402.18 | 2024-03 | 拼写检查 + 自动更正 |
| 11.2410.15 | 2024-11 | Rewrite；启动提速 >35% |
| 11.2501.29 | 2025-03 | Summarize；最近文件 |
| 11.2504.46 | 2025-05 | Write（AI 生成） |
| 11.2504.50 | 2025-05 | **轻量格式化 + Markdown**（粗体/斜体/链接/列表/标题），可在"格式化视图 / Markdown 源"间切换，可全局关闭 |
| 11.2508.28 | 2025-09 | Copilot+ PC 本地 AI |
| 11.2510.6 | 2025-11 | **Markdown 表格**、AI 流式输出 |
| 11.2512.10 | 2026-01 | 删除线、嵌套列表、What's New |
| 11.2605/2606 | 2026-06/07 | 启动更快、查找替换修复、`.markdown` 格式化 |

### 5.2 核心交互范式（TextE 应保留）

1. **先给空白画布**：启动即一个空标签/空窗口，**没有欢迎页、没有侧边栏**（GNOME Text Editor 的"最近文件侧边栏"是可选开关）。
2. **标题栏 = 文件名 + 修改标记 + 关闭按钮**：Win10/11 记事本把"未保存"体现在关闭按钮上；GNOME 用 Tab 图标 + 关闭按钮。TextE 用 `Adw.TabView` 的 `Adw.TabPage` 可同时表达。
3. **状态栏（Windows 10）显示三件事**：`第 X 行，第 Y 列 | 缩放 Z% | 编码 | 换行符`。→ TextE 页脚建议：`行/列`、`编码`（可点击切换）、`换行符`（可点击切换）、`选中字符数`。**编码与换行符做成可点击/菜单，是"记事本"用户最需要的显式反馈。**
4. **查找替换**：Ctrl+F / Ctrl+H，模型对话框；Win11 版改为**在编辑区顶部浮出的非模态条**（GNOME Text Editor 也是顶部选项条）。→ TextE 用 `Gtk.SearchBar`/搜索弹出层。
5. **换行/编码在"另存为"里改**：Windows 记事本传统如此；Win11 版把编码放在另存为，且**新文件默认 UTF-8（无 BOM）**。→ TextE："保存"沿用当前编码；"另存为"允许改编码 + BOM 选项。
6. **自动换行开关 + 缩放**（Ctrl+加/减/0）。
7. **大文件**：Win11 记事本 2022 年专门做了"超大文件滚动/替换加速"，它的做法是**分块视图 + 不在全缓冲区上做重排**。TextE 无法轻易达到，但应至少做到"到阈值就提示"。
8. **明确的"草稿/恢复"**：Win11 会自动保存会话（含未保存编辑），且**不影响磁盘文件**。

### 5.3 应避免（反面教材）

- **AI/格式化/Markdown 渲染**把记事本变成了"编辑器+文档处理器"，社区批评明显（heise/TechRadar 报道中的"feature bloat"争议）。TextE 的定位是**纯文本**，不应引入任何富文本/Markdown 渲染。
- **格式化视图与源视图的双模式**是巨大的状态机复杂度来源。
- 会话恢复如果**恢复的是二进制/超大文件内容**，会造成启动即卡死——TextE 的 session 里只存路径和光标位置，不存内容（或只对小于阈值的未保存草稿存内容）。

---

## 6. 横向技术专题（给 TextE 的具体建议）

### 6.1 文本 / 二进制判定的推荐算法（建议采用）

三级判定，**任何一级判为二进制即弹出"此文件疑似二进制，无法作为文本打开"对话框**（用户不可"强行打开"，与需求一致）：

**第 0 级：MIME 提示（弱否决）**
- `g_file_query_info_async(standard::content-type)` 或 `g_content_type_guess(basename, head, len)`；
- 若 `g_content_type_is_a(ct, "application/x-executable")`、`image/*`、`audio/*`、`video/*`、`application/zip`/`gzip`/`x-tar`、`application/pdf` → **直接拒绝**（无需读内容）。
- 注意：`g_content_type_guess` 只取开头 ~128 字节做 magic，对 `.txt` 扩展名可信度高，对无扩展名不可信 → **MIME 只作"否决"，不能作"通过"**。

**第 1 级：NUL 与多字节修正（GtkSourceView `is_utf8_sample` 的思路）**
- 扫描前 N 字节（建议 4 KiB，可调）：
  - 出现 `0x00`：
    - 若同一采样区内存在**合法的双字节/多字节 UTF-8 序列** → 视为文本（覆盖 UTF-16LE/BE、UTF-32 的"交错 NUL"）；
    - 否则 → **二进制**。
- 这一步直接解决 "UTF-8 文本里有 NUL（如从 grep 粘贴）" vs "PE/ELF 头部" 的混淆。

**第 2 级：zlib `txtvsbin` 白/灰/黑名单（主判据，建议照此实现）**
```
allow  = { 9(TAB), 10(LF), 13(CR), 32..255 }
gray   = { 7(BEL), 8(BS), 11(VT), 12(FF), 26(SUB), 27(ESC) }
block  = { 0..6, 14..31 }
若 采样区内 至少一个 allow 字节 且 没有任何 block 字节 → 文本；否则二进制。
```
- 优点：对**任意 8-bit 编码（GBK/Big5/Shift-JIS/EUC）几乎 100% 召回**，不会因为"高位置位"误判为二进制（这正是 zlib 论文强调的：高字节必须算作文本）。
- 兼容做法（Perl `-B`）：首 512 字节里 **NUL 即二进制**；否则"非常见控制字符 + 高位字符占比 > 30% ⇒ 二进制"。TextE 可以在第 2 级上叠加"block 字节计数 > 0 且 allow 占比 < 70% ⇒ 二进制"的柔和版本，降低误杀。

**建议不采用 libmagic**：它 BSD-2 许可可兼容，但引入 (~几 MB 的 magic.mgc + 平台差异 + Windows 构建) 与 TextE 的"轻量"目标冲突；MIME 白名单用 GLib 内建即可。

### 6.2 编码检测与转换流水线（建议采用）

```
read(4 KiB head)
  ├─ BOM? → (UTF-8 / UTF-16LE/BE / UTF-32LE/BE), 记录 has_bom，剥离 BOM 再解码
  └─ 无 BOM:
       1) g_utf8_validate(head)             → UTF-8（最常见、零成本）
       2) 若非法，uchardet_handle_data(head) → 返回 iconv 名 charset
            · 置信度低 / 返回空 / 返回 ASCII → 进入 3)
       3) 候选列表逐个 g_convert(head)，记录失败字节数；取"最少失败"者；
            · 平手时 UTF-8 优先（Notepadqq 的规则）
       4) 全部失败 → 弹出"选择编码"对话框（列出能完整/部分转换的编码，参考 Mousepad EncodingDialog），
            并把用户选择写入"该文件的历史编码"（按 inode/path 记忆）
```

实现细节（gedit 团队踩过的坑，务必写进实现规范）：

- **只解码一次，全量解码到 UTF-8，再插入 GtkTextBuffer**；不要在流式 chunk 边界上猜编码（GtkSourceView 只在首块猜，chunk 边界处的多字节截断会误判——`coderamp-labs/gitingest#594` 就是这个 bug）。
- **iconv 可能输出 NUL**（即使目标是 UTF-8）→ 解码后必须再做一次 `g_utf8_validate`，并对结果计数/转义。
- **内存预算**：TextE 的加载器应保证 **峰值 ≤ 2 × 文件大小 + 视图像素**；即"原始字节缓冲 + 已解码 UTF-8 缓冲"，插入 buffer 后立刻释放原始缓冲；不要同时持有三份。
- **保存**：按文档的 `encoding` + `has_bom` + `newline_type` 写回；新增"另存为"可改。**不要默认把 UTF-16 文件静默存成 UTF-8**。
- **Windows 兼容性**：`g_iconv_open("UTF-8","GBK")` 在 MSYS2/GLib 上可用；但 `SHIFT_JIS` 等别名在 win-iconv 中的名字要测试（`CP932`/`SJIS`）。建议在 Windows CI 里跑一个"编码往返"用例集。
- **uchardet 的角色**：**作为可选依赖**（`--with-uchardet`），无它时退化为 3) 的候选尝试。这样在轻量发行版上仍可编译，在中文/日文用户需求上又能提升准确率。

### 6.3 语法/配色"基本显示"方案（建议采用）

- 用 **GtkSourceView 5**（LGPL-2.1+，可安全链接；Windows 上 gvsbuild/MSYS2 均有）。
- **默认策略**：按 filename + content-type 猜语言；猜不到 → 不设语言（`set_language(NULL)`），但仍有**基础配色**（TextE 自己的 `TextE-soft.xml` 样式：正文前景/背景、选区、当前行、光标、匹配括号、搜索命中）→ 这满足"各种文本类型可以提供基本的配色显示"。
- **只随包附 3~6 个 `.lang`**（Markdown、JSON、INI/TOML、Shell、Python、C），其余依赖系统 `gtksourceview-5/language-specs`；找不到语言时不报错。
- **"大文件自动关高亮"**：超过 `~2 MiB` 或最长行 > `65,536` 字符时，默认 `set_highlight_syntax(false)`，并在状态栏提示"已为性能关闭高亮"（FeatherPad 的做法）。用户可在设置中改阈值。
- 提供**高亮总开关**（设置项），默认新装即开启但可一键变纯文本——这最符合"记事本"用户心智。

### 6.4 大文件策略（建议采用"有界 + 明确告知"）

| 层级 | 阈值（建议初值，可配置） | 行为 |
|---|---|---|
| 立即拒绝 | > 64 MiB 或 `g_content_type` 为二进制类 | 弹窗："文件过大/不是文本文件"，不加载 |
| 确认后加载 | 8 ~ 64 MiB、最长行 > 65,536、行数 > 750,000 | 先用 64 KiB 头部做二进制/编码判定 → 弹窗（`Adw.AlertDialog`）"该文件较大（X MiB），可能影响性能，仍要打开？" |
| 正常加载 | 其余 | 直接加载 |

- **不做"截断加载"**：对记事本用户，"打开一半"比"拒绝"更危险（保存即毁数据）。gedit 的历史做法（截断）应避免。
- **GtkTextView 的硬限制**：超长单行是 O(n²) 级排版问题，TextE 无法在控件层修复。若产品必须支持超长行，唯一可靠路径是**自定义 `Gtk.ListView` 行式视图**——但这会让 TextE 失去 GtkSourceView 的高亮/搜索/IM（输入法）能力，**建议短期不做**，改用阈值提示。

### 6.5 Wayland 注意点（建议采用）

- **不要用全局屏幕坐标**：GTK4 在 Wayland 下没有全局坐标；弹窗/菜单/搜索条一律用 `Gtk.Popover` / `Adw.Popover` / `Gtk.PopoverMenu`（GTK4 自动处理定位，GtkSourceCompletion 在 GTK4 已改进 Wayland 弹出定位）。
- **不要直接读写剪贴板主选择**（PRIMARY）：用 `Gdk.Clipboard`；Linux 的 X11/Wayland 差异由 GDK 处理。
- **输入法**：GtkSourceView 5 在 Wayland 与 X11+ibus 下都靠 GTK 的 IMContext；TextE 不要自绘光标（自绘光标会与 IME 预编辑窗冲突）。
- **窗口装饰**：Wayland 下 CSD 由 GTK 自绘；`Adw.ApplicationWindow` 默认就是 CSD，无需手动处理。**不要**调用任何 X11 专有 API（窗口管理器提示、`gtk_window_move`）；GTK4 已移除 `gtk_window_move`。
- **文件选择**：优先用 `Gtk.FileDialog`（GTK 4.10+，在 Flatpak 下自动走 portal）；老版本回退 `Gtk.FileChooserNative`。**不要**用 `GtkFileChooserDialog`（已被弃用，且 Flatpak 沙箱下不可用）。
- **托盘/全局快捷键**：Wayland 不允许全局热键，若将来要"快速记事"，只能用 `org.freedesktop.portal.GlobalShortcuts`（XDG Portal）。
- **高 DPI/分数缩放**：GTK4 在 Wayland 下分数缩放是合成器级的（像素完美）；`Gsk` 渲染器选择：默认保持自动，**不要**强制 `GSK_RENDERER=gl`（NVIDIA/Wayland 下不稳定），必要时允许用户设 `cairo` 作为回退。
- **拖放**：`Gtk.DropTarget`（GTK4 新 API），接收 `text/uri-list`；Wayland 下 DnD 跨进程需要 portal，GTK 已处理。

### 6.6 Vala + GTK4 工程要点（建议采用）

- **构建**：Meson（`gnome.modules`），Vala 编译器 ≥ 0.56；`gtk4`、`gtksourceview-5`、`libadwaita-1`、可选 `libuchardet` 用 `dependency()` 探测。
- **UI**：`GtkTemplate` + `.ui`（`.blp`/Blueprint 也可，但 Blueprint 在 Windows 工具链上多一跳），资源用 `gresource` 编译进二进制。
- **异步加载**：用 `async`/`yield`（GIO 的 async API 都有 `.async` 后缀），**不要**在加载时阻塞主循环；进度用 `GTask`/回调 → UI 的 `Adw.Banner` 或进度条。
- **签名**：Vala 的 `out string[]` 等参数与 `Vala` 的 `[CCode]` 注解在 GtkSourceView 5 vapi 上基本齐全（Arch 包中 `gtksourceview-5.vapi` 随开发包提供），但注意 `GtkSource.FileLoader` 的 `GSList*` 参数在 Vala 中需要 `GLib.SList` 包装。
- **Windows**：见 §8。

---

## 7. 许可证兼容性

### 7.1 TextE 的许可证前提

- TextE 采用 **GPLv3**。这里必须先区分 **`GPL-3.0-only`** 与 **`GPL-3.0-or-later`**：
  - 若 TextE 的 `COPYING` 声明为 **GPLv3-or-later**（推荐，见下），则**所有 GPLv2-or-later 代码可以并入**（GPLv2 §9 允许升级到 v3）；
  - 若声明为 **GPLv3-only**，则**GPLv2-only 与 GPLv2-or-later 的代码都不能并入**（GPLv2 与 GPLv3 不兼容），只能"重新独立实现其思路"。

**建议：TextE 在 `COPYING` 之外，每个源文件加 `SPDX-License-Identifier: GPL-3.0-or-later`**（GNOME 手册的 REUSE 规范），这样既能保证 "GPL v3 开源" 的产品承诺，又打开与 gedit/Mousepad/Leafpad（v2+）代码互操作的大门。

### 7.2 兼容性表

| 项目 / 库 | 许可证 | 链接/依赖 TextE（GPLv3） | 并入代码到 TextE | 复用其资源（图标/翻译/样式/语言定义） | 结论 |
|---|---|---|---|---|---|
| **GTK4** | LGPL-2.1+ | ✅ | ✅（LGPL §3：须允许用户替换库；混合后整体可 GPLv3） | ✅ 主题/符号图标（部分 CC-BY-SA/LGPL） | **可依赖、可改** |
| **GtkSourceView 5** | **LGPL-2.1-or-later** | ✅ | ✅ | `.lang` 文件与 `styles/*.xml`：`share/gtksourceview-5` 下多为 LGPL/BSD 风格；**逐个文件确认 SPDX** | **主控件，可依赖** |
| **libadwaita** | LGPL-2.1+ | ✅ | ✅ | 同上 | **可依赖** |
| **libgedit-gfls** | **LGPL-3.0-or-later** | ✅（LGPLv3 与 GPLv3 完全兼容） | ✅（须遵守 LGPLv3 条款） | ✅ | **若想复用文件加载内核，这是最干净的 LGPL 底座**（注意它面向 GTK3，且是 GType 库，可在 GTK4/Vala 中独立使用） |
| **libgedit-tepl / libgedit-gtksourceview** | LGPL-3.0+ / LGPL-2.1+ | ✅ | ✅ | ✅ | 可依赖，但均为 **GTK3**，对 TextE 价值有限 |
| **uchardet / libuchardet** | **MPL-1.1 / GPL-2.0-or-later / LGPL-2.1-or-later**（三选一） | ✅（作为库动态链接选 LGPL-2.1+ 即可） | ⚠️ 若"内置源码"请选 MPL-1.1 分支（MPL 文件级 copyleft，可并入 GPLv3，但要保留声明与文件级修改说明） | — | **推荐动态链接**，避开源码内嵌的许可证细节 |
| **GNOME Text Editor** | **GPL-3.0-or-later**（主）；`modelines/modeline-parser.*` 为 GPL-2+；部分辅助文件 LGPL-2.1+/LGPL-3+；appdata CC0 | ❌ 不能"链接"（不同程序） | ✅ **可以并入**（同为 GPLv3+，保留版权声明、标注修改，整体发布为 GPLv3+）。注意 `modelines/` 部分是 GPLv2+，在 TextE 声明 v3-or-later 后可并入；v3-only 则不可 | appdata CC0 可随意用；`help/` 为 CC-BY-SA-3.0（须署名+同协议，通常不适合作为程序资源） | **最值得读的样板代码**；抄写时保留源文件头 |
| **gedit** | **GPL-2.0-or-later** | ❌ | ⚠️ **仅当 TextE 声明 GPL-3.0-or-later 时可并入**；GPLv3-only 时不可 | 翻译.po 等随 GPLv2+ 条款 | **不可直接抄进 v3-only**；思路可借鉴（本报告即如此） |
| **Mousepad** | **GPL-2.0-or-later** | ❌ | ⚠️ 同上，仅 GPLv3-or-later 可并入 | 同上 | **只借鉴思路**（编码表/BOM 表可作为规范重写，不复制代码） |
| **Leafpad** | **GPL-2.0**（README/COPYING 为 v2；部分发行版认作 v2+，**证据冲突，按 v2-only 处理最安全**） | ❌ | ❌（v2-only 与 GPLv3 不兼容） | ❌ | **只能参考交互** |
| **l3afpad** | GPL-2.0+ | ❌ | ⚠️ 同 gedit/Mousepad | — | 只参考 |
| **elementary Code** | **GPL-3.0**（COPYING 为 v3；GPLv3-only 还是 v3+ 需看文件头） | ❌ | ⚠️ 若为 v3-only 可并入（同为 GPLv3）；若是 v3+ 也可。**但代码是 GTK3+Granite，移植成本高于价值** | — | 参考其 GTK4 迁移分支 |
| **Notepadqq** | **GPL-3.0** | ❌ | ⚠️ 技术上可并入，但 C++/Qt 代码无迁移价值 | — | 只学习其 uchardet 用法 |
| **libmagic (file)** | **BSD-2-Clause** | ✅ | ✅ | — | 许可没问题，但**不建议引入**（见 §6.1） |
| **GNU iconv (libiconv)** | **LGPL-2.1+** | ✅（Windows 上 MSYS2 提供） | ✅ | — | **Windows 构建必需项之一** |
| **libspelling** | LGPL-2.1+ | ✅ | ✅ | — | 若做拼写检查（非必须） |
| **gspell** | LGPL-2.1+ | ✅ | ✅ | — | 同上 |
| **libeditorconfig** | BSD-ish | ✅ | ✅ | — | TextE 不需要（不做开发环境） |
| **PCRE2**（GtkSourceView 依赖） | BSD-3 | ✅ | — | — | 间接依赖 |

### 7.3 资源复用的具体注意事项

1. **GtkSourceView 的语言定义与样式**：`data/language-specs/*.lang` 与 `data/styles/*.xml` 各自带有 SPDX 头（多为 LGPL-2.1+ 与 BSD-3 混）。**如果要打包进 TextE 自己的 gresource**，请只挑选明确许可的少数文件，并保留文件头注释；最稳妥的做法是**不内嵌**，运行时由 `GtkSourceLanguageManager` 从系统路径加载（`XDG_DATA_DIRS`），TextE 只打包自己写的 3-6 个 `.lang` 与 1 个大样式。
2. **图标**：Adwaita 图标集（LGPL-3+/CC-BY-SA-3.0 混合）在 GTK4 下一般由图形栈提供；自绘图标建议用 Inkscape 原创新文件，或使用 CC0 图标集（如 GNOME 的 `adwaita-icon-theme` 中 CC-BY-SA 部分需署名）。
3. **翻译**：不要直接 `msgmerge` 别人的 `.po`（著作权归译者）；用术语表（`po/glossary`）对齐术语即可。
4. **"思路"与"代码"的边界**：算法（BOM 字节表、whitelist 算法、30% 规则）本身是**事实/思想**，可以独立实现；但**逐行结构、变量命名、注释的复制**属于衍生作品。本报告的每一处"建议采用"都应是**理解后重写**，并在提交信息里注明灵感来源（如 "inspired by zlib txtvsbin, see docs/research/oss-editors.md"）。
5. **`GPL-3.0-or-later` 的可选项**：如果团队希望未来能接纳 gedit/Mousepad 的片段，就用 `or-later`；如果只用 GNOME Text Editor/GtkSourceView，`v3-only` 也完全够用。**两者之间不能"事后"随意切换**（只能向更宽松方向或征得全部贡献者同意）。

---

## 8. Windows 移植与 Wine 兼容性经验

### 8.1 构建工具链

| 路径 | 说明 | 对 TextE |
|---|---|---|
| **MSYS2 UCRT64** | `pacman -S mingw-w64-ucrt-x86_64-{gtk4,gtksourceview5,libadwaita,vala,gcc,pkg-config,gettext}`；Vala 0.56.x 在 MSYS2 里有 `gtksourceview-5.vapi`（若 GTK4 vapi 随 `mingw-w64-ucrt-x86_64-gtk4` 提供） | **推荐**：与 Linux 上 `valac --pkg` 的用法完全一致 |
| **gvsbuild**（Visual Studio 2022） | 官方脚本构建 GTK 栈；CI 产物含 **GtkSourceView5**、Adwaita 图标；不含 Vala（Vala 仍来自 MSYS2 或单独安装） | 发布级构建质量更高，但 Vala → C 之后的 C 编译要在 VS 里做，配置繁琐 |
| **交叉编译（Linux → mingw-w64）** | 需要自行下载 MSYS2 库并修正 `.pc` 的 prefix；Vala 先生成 C，再用 `x86_64-w64-mingw32-gcc` 编译 | 无 Wine 之外的测试手段时风险较高 |

### 8.2 GTK4 Win32 后端现状与已知问题（2026）

- Win32 是 GTK 在 Windows 上的**默认 GDK 后端**（`gdk/win32`），使用 DirectComposition（DComp）做透明/渲染合成；4.20 起 DComp 先是默认，后（4.22.x 后）改为 opt-in（`GDK_DEBUG=dcomp`）。
- **已知回归（4.20 ~ 4.24，2026-10 仍存在）**：Win32 上 WGL 不可用而回退到 **EGL** 时，`egl_native_window` 未设置 → **GL 渲染器"成功"但什么都不画**。临时规避：`GDK_DISABLE=egl`（GTK 退到 Cairo 渲染）或 `GSK_RENDERER=cairo`。
- **建议**：Windows 端在**应用启动早期**（`main()` 里、`Gtk.Application` 初始化前）检测平台，若为 Win32 且用户未显式设置 `GSK_RENDERER`，默认 `g_setenv("GSK_RENDERER","cairo")`——**对纯文本编辑器，Cairo 渲染完全够用，且规避 GPU 驱动碎片化**（NVIDIA/Nahimic 等问题在 GTK 文档里也有记录）。
- **Wine**：Wine 下的 D3D/OpenGL 子集与 DComp 行为差异大，**Wine 能跑不代表真机 OK**；Wine 测试建议只做"启动、打开/保存、编码、快捷键"的功能冒烟，渲染与 IME 必须在真机验证。
- **字体**：Windows 默认无等宽 CJK 字体；文本编辑器应显式选 `Cascadia Mono`/`Consolas` 并回退到 `Noto Sans Mono CJK SC`（若安装）或系统字体；GTK 的字体配置 `etc/gtk-4.0/settings.ini` 可在打包时写入。
- **文件路径/编码**：Windows 的 `argv` 是 UTF-16 → GLib 转换；**避免**在 Vala 里用 `char*` 路径直接 `open()`，一律用 `GFile`/`GLib.Path`。
- **换行**：Windows 用户期望 CRLF；首次新建空文档在 Windows 上默认 `\r\n`（可通过设置覆盖），打开已有文件时**保留原换行**。
- **编码**：Windows 记事本历史默认 ANSI（即系统代码页，简中为 CP936/GBK）；TextE 在 Windows 上的"新建文件编码"建议**默认 UTF-8（无 BOM）**（与 Win10 1903+ 记事本一致），并在"另存为"里列出 GBK/GB18030。
- **图标/应用身份**：Windows 打包可参考 gedit 的做法（MS Store 或 MSIX）；独立分发可用 zip + `*.exe`，注意随包附带 GTK 的 `share/icons`、`share/glib-2.0/schemas`（`glib-compile-schemas` 必须在 CI 里跑）、`etc/gtk-4.0/settings.ini`。

### 8.3 Wayland + Windows 双平台的抽象边界（建议）

- **平台差异只出现在 3 个地方**：① 默认换行符/编码；② 渲染器选择；③ 字体与主题。其余全部用 GTK/GIO 抽象 API。
- 建议 TextE 定义一个 `TextE.Platform` 单例（`is_win32`、`default_newline`、`default_encoding`、`font_family`），所有 UI 不直接判断平台。
- **不要**为 Windows 写第二套 UI（如 Win32 原生控件）：与"GTK4 标准风格"和"单一代码库"冲突。gedit 50 的 MS Store 版就是同一套 GTK UI。

---

## 9. 对 TextE 的"建议采用 / 避免"清单

### 9.1 建议采用

| 编号 | 措施 | 来源 |
|---|---|---|
| A1 | `Adw.ApplicationWindow` + `Adw.TabView` + `Adw.TabBar`；每 Tab 一个 `TextE.Page` | GNOME Text Editor |
| A2 | 文档 = `GtkSourceBuffer` 子类，持有 `GFile`/`GtkSourceFile`/encoding/newline/bom；视图 = `GtkSourceView` 子类 | GNOME Text Editor、Mousepad |
| A3 | 加载：**先读 4~64 KiB 头 → 二进制判定 → BOM → UTF-8 校验 → uchardet → 候选尝试 → 用户选择**；只解码一次，峰值内存 ≤ 2×文件 | gedit 团队的目标方案 + GtkSourceView `is_utf8_sample` |
| A4 | 二进制判定三级：MIME 否决 → NUL+多字节修正 → zlib txtvsbin 名单 | GtkSourceView + zlib + Perl |
| A5 | 到阈值弹窗确认、超上限拒绝；不做截断加载 | gedit 49（拒绝 200MB）、GtkSourceView 5.23 policy |
| A6 | 大文件/超长行自动关闭语法高亮，状态栏提示 | FeatherPad |
| A7 | 状态栏：行/列 · 编码（可点）· 换行（可点）· 字符数 | Windows Notepad |
| A8 | 顶部非模态查找替换条（`Gtk.SearchBar`） | Win11 Notepad、GNOME Text Editor |
| A9 | 新建文档时用"前 4095 字符 + 文件名"猜语言 | GNOME Text Editor `guess_content_type` |
| A10 | 会话恢复只存路径+光标，不存文件内容 | 反面教训（GNOME Text Editor 二进制卡死） |
| A11 | Windows 默认 `GSK_RENDERER=cairo`；Linux 用默认；Wayland 下不假设全局坐标 | GTK Win32 回归 |
| A12 | SPDX `GPL-3.0-or-later` 头 + REUSE | GNOME 手册 |
| A13 | uchardet 作为**可选**依赖，动态链接 | Notepadqq/Tepl 实践 |
| A14 | 用 `Gtk.FileDialog`（portal 友好） | GTK4 文档 |
| A15 | Windows 新建默认 UTF-8 无 BOM，另存为提供 GB18030/GBK/Big5/Shift-JIS | Win10 记事本行为 + CN 用户需求 |

### 9.2 避免

| 编号 | 避免 | 原因 |
|---|---|---|
| B1 | 插件系统、项目树、终端、Git 集成 | 与"纯文本编辑器"定位冲突；gedit/elementary 的维护负担 |
| B2 | QtWebEngine/WebView | Notepadqq 的体积/内存反例 |
| B3 | Markdown/富文本"格式化视图" | Win11 Notepad 功能膨胀争议；状态机复杂 |
| B4 | 默认开启拼写检查/AI | 与"记事本"预期冲突 |
| B5 | 依赖 libmagic | 构建与体积成本；GLib MIME 够用 |
| B6 | curl 整文件到内存 + 一次性插入（无条件） | 无界内存；Mousepad 的反例 |
| B7 | 静默替换非法字节后**允许保存**（不提示） | 会造成数据损坏；`g_utf8_make_valid` 只应在"只读/另存为"场景用 |
| B8 | 在 GUI 线程里做编码检测/转换 | uchardet 在 1MB 上可感知耗时 |
| B9 | 复制 gedit / Mousepad / Leafpad 源码（除非改为 v3-or-later 且逐文件核对） | 许可证 |
| B10 | 复制 GtkSourceView 的 `.lang` 全量进 gresource | 许可证混合 + 更新维护负担 |
| B11 | 依赖 GTK4 的 X11 专有 API、`gtk_window_move`、全局热键 | Wayland 限制 |
| B12 | 在 Windows 上强制 `GSK_RENDERER=gl` | GTK 4.20+ Win32 EGL 回归 |
| B13 | 把 Wine 的通过当作 Windows 兼容性结论 | 渲染/IME/DPI 差异大 |

### 9.3 建议的 TextE 模块草图（供后续设计文档细化）

```
src/
  main.vala
  application.vala
  window.vala                  // Adw.ApplicationWindow + TabView
  page.vala                    // Tab 内容：搜索条 + SourceView + 状态栏
  document/document.vala       // GtkSourceBuffer 子类：编码/换行/BOM/修改状态/草稿
  document/file-loader.vala    // 异步：头部采样 → 判定 → 解码 → 插入
  document/file-saver.vala     // 按 encoding+newline+bom 写回（原子写：临时文件+rename）
  document/binary-detector.vala// MIME 否决 + NUL/多字节 + txtvsbin
  document/encoding-detector.vala // BOM / UTF-8 / uchardet(可选) / 候选尝试
  document/encoding-table.vala // iconv 名称表（GB18030…），独立实现
  document/file-limits.vala    // 阈值与用户决策枚举
  ui/statusbar.vala            // 行/列、编码、换行、字符数
  ui/encoding-dialog.vala      // "选择编码"（完整/部分转换）
  ui/settings.vala             // GSettings（Adw.PreferencesWindow）
  platform/platform.vala       // is_win32 / 默认换行/编码/字体/渲染器
```

---

## 10. 参考链接

**GNOME Text Editor**
- 仓库：https://gitlab.gnome.org/GNOME/gnome-text-editor
- 依赖与 README：https://github.com/GNOME/gnome-text-editor/blob/main/README.md
- 作者介绍（2021）：https://blogs.gnome.org/chergert/2021/03/11/a-gtk-4-based-text-editor/
- 源码：`src/editor-document.c`（加载/保存/guess_content_type）、`src/editor-window.c`（TabView 迁移）
- Debian copyright（许可证明细）：https://tracker.debian.org/media/packages/g/gnome-text-editor/copyright-43.2-1
- 二进制致卡死：https://askubuntu.com/questions/1455074/
- 非 UTF-8 误导提示：https://bugs.launchpad.net/ubuntu/+source/gnome-text-editor/+bug/2020174

**gedit / Gedit Technology**
- gedit：https://gitlab.gnome.org/World/gedit/gedit
- libgedit-gfls：https://gitlab.gnome.org/World/gedit/libgedit-gfls
- GflsIconv 文档（iconv 坑）：https://gedit-text-editor.org/developer-docs/libgedit-gfls-1/libgedit-gfls-1-GflsIconv.html
- 2025-08 博客（GtkSourceEncoding/uchardet 准备）：https://gedit-text-editor.org/blog/2025-08-14-mid-august-news.html
- 2026-05 博客（加载重写进展）：https://gedit-text-editor.org/blog/2026-05-29-news.html
- uchardet 提案原始讨论（bug 669448）：https://bugzilla.gnome.org/show_bug.cgi?id=669448
- gedit 49 大文件加速/200MB 上限：https://ubuntuhandbook.org/index.php/2026/01/gedit-49-0-faster-big-file
- gedit 50 Windows（MS Store）：https://gedit-text-editor.org/blog/2026-05-29-news.html

**GtkSourceView 5**
- 仓库：https://gitlab.gnome.org/GNOME/gtksourceview
- NEWS（5.22/5.23 的 size/line/decide-policy 阈值）：https://github.com/GNOME/gtksourceview/blob/master/NEWS
- `GtkSourceFileLoader` 源码（policy/阈值）：https://github.com/GNOME/gtksourceview/blob/master/gtksourceview/gtksourcefileloader.c
- `GtkSourceBufferOutputStream` 源码（`is_utf8_sample`/`guess_encoding`）：https://github.com/GNOME/gtksourceview/blob/master/gtksourceview/gtksourcebufferoutputstream.c
- 语言定义 v2.0 教程：https://gnome.pages.gitlab.gnome.org/gtksourceview/gtksourceview5/lang-tutorial.html
- JIT（PCRE2）博文：https://blogs.gnome.org/chergert/2020/09/30/gtksourceview-gets-a-jit/
- 性能博文（行号渲染）：https://blogs.gnome.org/chergert/2024/01/20/faster-numbers/

**Mousepad**
- 仓库：https://gitlab.xfce.org/apps/mousepad
- 文档（定位）：https://docs.xfce.org/apps/mousepad/start
- NEWS（0.6.x/0.7.0）：https://gitlab.xfce.org/apps/mousepad/-/blob/master/NEWS
- 源码：`mousepad/mousepad-file.c`（BOM/转换/换行）、`mousepad/mousepad-encoding.c`（编码表/BOM 表）、`mousepad/mousepad-encoding-dialog.c`（逐编码测试）
- 0.6.0 发布：https://mail.xfce.org/pipermail/xfce-announce/2023-February/001239.html

**uchardet**
- 项目页：https://www.freedesktop.org/wiki/Software/uchardet/
- 仓库：https://gitlab.freedesktop.org/uchardet/uchardet
- Mozilla 算法论文：https://www-archive.mozilla.org/projects/intl/universalcharsetdetection

**二进制判定**
- zlib `txtvsbin.txt`：https://github.com/google/filament/blob/main/third_party/libz/doc/txtvsbin.txt
- Perl `-T/-B` 原理复述：https://eli.thegreenplace.net/2011/10/19/perls-guess-if-file-is-text-or-binary-implemented-in-python
- GLib `g_utf8_validate` 文档（NUL 规则）：https://docs.gtk.org/glib/func.utf8_validate.html
- GTK 列表 "NUL 与文本" 讨论：https://mail.gnome.org/archives/gtk-devel-list/2008-October/msg00019.html
- Shared MIME-info 规范（检查顺序建议）：https://specifications.freedesktop.org/shared-mime-info/latest-single
- libmagic（BSD-2）：https://man.archlinux.org/man/libmagic.3.en

**其他编辑器**
- elementary Code：https://github.com/elementary/code
- Notepadqq：https://github.com/notepadqq/notepadqq ；2.1.0：https://github.com/notepadqq/notepadqq/releases/tag/v2.1.0
- Leafpad：http://tarot.freeshell.org/leafpad ；镜像 https://github.com/tarot231/leafpad
- l3afpad（GTK3 分支）：https://github.com/stevenhoneyman/l3afpad

**Windows Notepad**
- 2025-11 表格与流式 AI：https://blogs.windows.com/windows-insider/2025/11/21/notepad-update-begins-rolling-out-to-windows-insiders
- 2025-05 轻量格式化：https://blogs.windows.com/windows-insider/2025/05/30/text-formatting-in-notepad-begin-rolling-out-to-windows-insiders
- 版本时间线汇总：https://techdows.com/new-features-in-notepad-in-windows-11.html
- 功能膨胀争议：https://www.heise.de/en/news/Windows-Notepad-gets-tables-and-streaming-AI-11090968.html

**GTK4 / Vala / Windows**
- GTK on Windows（MSYS2/gvsbuild）：https://www.gtk.org/docs/installations/windows
- GTK4 文档：Using GTK on Windows：https://docs.gtk.org/gtk4/windows.html
- GTK4 文档：Using GTK with Wayland：https://docs.gtk.org/gtk4/wayland
- GTK4 Win32 EGL 回归讨论（2026-10）：https://discourse.gnome.org/t/gtk-win32-egl-backend-never-sets-the-egl-native-window-gl-renderer-presents-nothing-regression-since-4-20/39590
- GTK 4.20 发布说明（Wayland 改进）：https://www.phoronix.com/news/GTK-4.20-Released
- gvsbuild：https://github.com/wingtk/gvsbuild
- Vala on Windows：https://docs.vala.dev/developer-guides/vala-on-windows.html
- MSYS2 Vala 包：https://packages.msys2.org/packages/mingw-w64-ucrt-x86_64-vala
- GTK 与 Vala 绑定：https://www.gtk.org/docs/language-bindings/vala/

**许可证**
- SPDX GPL-2.0-or-later：https://spdx.org/licenses/GPL-2.0-or-later.html
- GNOME 法律与 REUSE 规范：https://handbook.gnome.org/development/legal.html
- Gedit Technology 商业/许可说明（libgedit 为 LGPL）：https://gedit-text-editor.org/b2b.html
- libgedit-gfls 许可证（LGPL-3.0+）：https://archlinux.org/packages/extra/x86_64/libgedit-gfls/
- uchardet 许可证：https://wiki.freedesktop.org/Software/uchardet/

---

## 附录 A：编码检测算法伪代码（供实现阶段直接参照）

```vala
// TextE.EncodingDetector.detect(head : Bytes, path : File) : Detection
const size_t SAMPLE = 64 * 1024;

Detection detect(Bytes head, string? basename) {
    // 0. BOM
    var bom = read_bom(head);                 // {utf8,utf16le,utf16be,utf32le,utf32be,utf7,none}, length
    if (bom != none)
        return { charset: bom_charset, has_bom: true, confidence: HIGH };

    // 1. UTF-8 (严格，失败时记录第一个坏字节位置)
    if (g_utf8_validate(head.data, head.size, out end))
        return { charset: "UTF-8", has_bom: false, confidence: HIGH };

    // 2. uchardet（可选）
    var u = uchardet_new();
    uchardet_handle_data(u, head.data, head.size);
    uchardet_data_end(u);
    var cs = uchardet_get_charset(u);
    uchardet_delete(u);
    if (cs != "" && cs != "ASCII")
        return { charset: cs, has_bom: false, confidence: MEDIUM };

    // 3. 候选逐个尝试，统计失败字节
    best = null; best_fail = size_t.MAX;
    foreach (var cand in candidates /* UTF-8, locale, GB18030, GBK, BIG5, SHIFT_JIS, EUC-JP, EUC-KR, WIN-1252, ISO-8859-15, ... */) {
        var r = try_convert_count_failures(head, cand);   // 用 g_iconv 流式，EILSEQ 时跳过 1 字节
        if (r.fail == 0) return { charset: cand, confidence: HIGH };
        if (r.fail < best_fail) { best = cand; best_fail = r.fail; }
    }
    if (best != null && best_fail * 50 < head.size)          // 失败率 < 2%
        return { charset: best, confidence: LOW };
    return { charset: null, confidence: NONE };              // 弹"选择编码"对话框
}
```

## 附录 B：二进制判定的最终规则（一句话）

> **先看 MIME 是否属于明确的二进制族；再看采样区：出现 NUL 但不能解释为 UTF-16/32 的多字节交错 ⇒ 二进制；否则若出现任何 `block` 字节（0-6、14-31）或超过 30% 的"非常规控制字符"⇒ 判定为二进制；其余一律视为文本。**

## 附录 C：调研的局限

- GNOME Text Editor 与 GtkSourceView 的部分源码通过 GitHub 镜像获取（GitLab 直连返回 406），与上游主线可能有一两个提交的差异；结论基于 2026-12 前后可获取的最新主线。
- gedit 的 libgedit-gfls 文件加载重写仍在进行（2026-05 博客明确"more work is necessary"），其最终方案（尤其 uchardet 是否落地）可能与本文描述有出入。
- Mousepad 0.7.0 的二进制判定未在源码中找到独立实现（`mousepad_file_open` 中仅有 UTF-8 校验），若后续版本新增，应更新本文。
- Windows 端的 GtkSourceView 5 在 MSYS2 中的版本可能与 Linux 不同步（影响 5.22/5.23 新阈值 API 的可用性），打包时需检查 `pkg-config --modversion gtksourceview-5`。
