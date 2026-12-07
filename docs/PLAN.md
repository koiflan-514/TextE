# TextE 架构与开发计划（PLAN）

> 文档版本：1.2（2026-12-07 文档同步；架构与接口未变）
> 日期：2026-12-03（初版）；最后核对：2026-12-07
> 状态：定稿并已实施（M1–M4 完成；当前项目版本 0.1.0，测试结果见 `docs/TEST-REPORT.md`）
> 上游依据：`docs/research/oss-editors.md`、`docs/research/toolchain-env.md`
> 配套文档：`docs/SPEC.md`（功能与验收）、`docs/CONVENTIONS.md`（编码与工程规范）
>
> **修订记录**：
> - 1.2（2026-12-07）：同步已安装依赖与构建实现（uchardet 可选 + vapi 守卫）、补充 M1–M4 实施状态；不改变架构/接口契约。
> - 1.1（2026-12-03）：按用户终裁修订多标签、GtkSourceView5、Linux/Wayland 范围。

---

## 0. 决策摘要

| 决策项 | 结论 | 一句话理由 |
|---|---|---|
| 语法/配色显示 | **GtkSourceView5（GSV5）** 作为显示控件与高亮引擎 | 用户终裁；覆盖全语言库，满足“各种文本类型” |
| 文件加载/编码/二进制/保存 | **TextE 自建层**（Document/FileLoader/FileSaver/EncodingDetector/BinaryDetector） | GSV5 自带 FileLoader 存在二进制误判/编码误报；必须自建规避 |
| UI 框架 | **纯 GTK4 + 自写 CSS**（**不**用 libadwaita） | “标准 GTK4 风格”即自带 Adwaita；零额外依赖；风险最低 |
| 多标签 | **纳入 v1**（`Gtk.Notebook`） | 用户终裁；多标签多文档为正式需求 |
| 编码识别 | **自建四步流水线 + uchardet（64 KiB 采样）** | uchardet 快且小；纯 GLib 试解码无法区分 GBK/Big5 |
| 二进制判定 | **自建三级判定，命中即弹窗拒绝（不提供强制打开）** | 忠实用户“不能打开二进制文件编辑” |
| 大文件策略 | **阈值 + 明确告知 + 高亮降级，绝不截断加载** | 保护数据；GTK 超长行有结构性性能问题 |
| 本期平台 | **仅 Linux / Wayland**；Windows 仅路线文档 | 用户终裁；不做 mingw 交叉、不交付 Windows 产物 |
| 语言/构建 | Vala 0.56.19 + Meson 1.12.1 + gcc 16.2.1 + GTK 4.24.2 + GLib 2.90.2 + **GtkSourceView5 5.22.0** | 本机已实测（GSV5 已安装） |

> ### ⚠️ 依赖前提（显著标注）
>
> **本方案需要系统安装 `gtksourceview5`。** 安装命令：`sudo pacman -S gtksourceview5`（5.22.0，约 5.7 MiB）。
> 调研阶段该安装由另一环境 Agent 并行完成；当前环境已安装 5.22.0，TextE 不随包分发 GSV5。
> GSV5 的 Vala vapi 来源结论见 §5.3。
>
> 其余依赖（GTK4 4.24.2、libuchardet 0.0.8、Vala、Meson、gcc、libxml2、pcre2）本机均已具备。

---

## 1. 技术选型决策与理由

### 1.1 高亮方案：GtkSourceView5（**选定·用户终裁**）

**决策**：使用 GtkSourceView 5（`GtkSource.View` / `GtkSource.Buffer` / `GtkSource.LanguageManager` / `GtkSource.StyleSchemeManager`）作为**显示控件与高亮引擎**；放弃自研高亮规则表。

**理由**
1. **用户终裁**：明确改用 GtkSourceView5，并知晓需安装 `gtksourceview5`。
2. **“各种文本类型”覆盖**：GSV5 随发行版提供约 182 种 language-specs、13 套配色；`LanguageManager` 按文件名/MIME 自动识别，最契合“各种文本类型的基本配色显示”。
3. **维护成本低**：无需维护自研语言规则；“基本配色”由成熟引擎提供。
4. **许可证兼容**：GSV5 为 LGPL-2.1-or-later，动态链接 GPLv3 项目无争议。

**边界（关键，不可逾越）**：GSV5 **只**负责“显示 + 高亮”。**文件加载、编码自动识别、二进制判定、保存仍由 TextE 自建层完成**，**不使用** `GtkSource.FileLoader / FileSaver / Encoding`——调研（`oss-editors.md` §1.3/§1.4）已证明其加载器会把二进制当文本并卡死、对非 UTF-8 误报“无权限”。GSV5 的加载器仅作为“反面对照”，不接入主流程。

**大文件降级**：GSV5 高亮正则为上下文状态机，长行/大文件显著吃 CPU。策略：>`HIGHLIGHT_MAX_BYTES`(2 MiB) 或 单行 >65536 字符 或 行数 >750000 → `buffer.highlight_syntax = false` + 状态栏提示（`HighlightController.update_for_size`）。

### 1.2 UI 框架：纯 GTK4 + 自写 CSS（**选定**）

**决策**：不使用 libadwaita；GTK4 自带 Adwaita 主题 + `data/style.css`；多文档用 `Gtk.Notebook`；偏好设置用 `Gtk.Window` + `Gtk.ListBox`/`Gtk.Grid`。

**理由**
1. “标准的 GTK4 前端风格”字面即 GTK 自带 Adwaita 主题。
2. 零额外依赖，与“轻量”一致；libadwaita 会 +5.3 MiB 且“很 GNOME”，Windows 上违和。
3. 本期仅 Linux/Wayland，纯 GTK4 风险最低、依赖最少。
4. 记事本 UI 简单，`Gtk.HeaderBar`/`Gtk.PopoverMenu`/`Gtk.AlertDialog`/`Gtk.Notebook` 够用，无需 `Adw.TabView`。

**代价与缓解**：无 `Adw.ToastOverlay/Banner/PreferencesWindow`，用 GTK4 原生组件自建；**UI 层与核心解耦**，未来可替换视图层。

### 1.3 编码识别：自建 + uchardet

见 SPEC FR-3。BOM → 严格 UTF-8 → uchardet(64 KiB) → 候选逐个尝试（UTF-8 tie-break）→ 用户选择。uchardet 可选依赖（默认开），缺失时退化为候选尝试。运行时动态链接 libuchardet（许可证按 GPL-2.0-or-later 使用，见 CONVENTIONS）。

### 1.4 二进制判定：自建三级

见 SPEC FR-5。MIME 否决 → NUL+多字节修正 → 控制字符占比。命中即 `Gtk.AlertDialog` 拒绝，**不提供强制打开**。

### 1.5 依赖清单

| 依赖 | 类型 | 版本要求 | 本机 |
|---|---|---|---|
| GTK4 | 必需 | ≥ 4.10（用 `Gtk.FileDialog`；实际只用 ≤4.22 API） | 4.24.2 ✅ |
| **GtkSourceView 5** | **必需** | ≥ 5.10 | **5.22.0 ✅（已安装）** |
| GLib/GIO/GObject | 必需 | ≥ 2.76 | 2.90.2 ✅ |
| libxml2 / pcre2 | 必需（GSV5 传递依赖） | — | 2.15.4 / 具备 ✅ |
| libuchardet | 可选（默认开） | ≥ 0.0.8 | 0.0.8 ✅ |
| Vala / Meson / Ninja / gcc | 构建 | Vala ≥ 0.56 / Meson ≥ 1.2 | 0.56.19 / 1.12.1 / 1.13.2 / 16.2.1 ✅ |

> 上表为调研阶段基线；2026-12-07 核对时所有必需依赖均已满足，构建与测试通过。

**不引入**：libadwaita、libmagic、ICU（仅对比，不链接）、Web 引擎、任何 IDE/插件库。

---

## 2. 架构总览

分层（自底向上），**UI 层与核心解耦；GSV5 仅显示/高亮**：

```
┌───────────────────────────────────────────────────────────────┐
│ 应用外壳层 (WP-3)                                                │
│   TextE.Application → TextE.Window(Gtk.Notebook 多标签) → Page  │
│   Page 内: TextE.SourceView(GtkSource.View) + FindBar + StatusBar│
│   TextE.Platform（平台差异：默认换行/编码/字体/渲染器）           │
├───────────────────────────────────────────────────────────────┤
│ GSV5 集成层 (WP-2)  —— 仅“视图配置 + 语言识别 + scheme + 降级”    │
│   TextE.SourceViewFactory / HighlightController / LanguageSupport│
├───────────────────────────────────────────────────────────────┤
│ 文档核心层 (WP-1)  —— 自建文件/编码/二进制/保存                 │
│   TextE.Document(持有 GtkSource.Buffer) / FileLoader / FileSaver │
│   BinaryDetector / EncodingDetector / EncodingTable / FileLimits │
├───────────────────────────────────────────────────────────────┤
│ 基础：GTK4 / GtkSourceView5 / GLib / GIO / (libuchardet)          │
└───────────────────────────────────────────────────────────────┘
```

- **依赖方向**：WP-3 → WP-2 → WP-1；WP-1 依赖 GtkSource.Buffer（GSV5）与 GLib；WP-2 依赖 WP-1 + GSV5；WP-3 依赖 WP-1/WP-2 + GTK4。WP-4 只提供构建/资源/测试基座，不写业务源码。
- **数据流单一真相**：`TextE.Document` 持有文件状态（编码/换行/BOM/修改）与 `GtkSource.Buffer`；`Page` 是“视图 + 编排”；`HighlightController` 只对 buffer 设 language/scheme/highlight_syntax。

---

## 3. 模块划分与精确接口契约

> 命名空间统一 `TextE`。类均可为 `GLib.Object` 派生（除明确为 GTK 控件者）。以下签名即**并行开发对接契约**，各包按此实现/调用，**签名/类名不得擅自更改**。
> 约定：异步方法 `async` + `Cancellable?`；可失败 `throws GLib.Error`；通知用信号；`notify` 属性用 `get/set`。

### 3.1 `src/platform.vala`（WP-3）

```vala
namespace TextE {
  public class Platform : GLib.Object {
    public static bool is_win32 { get; }
    public static string default_newline { get; }     // Linux "lf" / Win "crlf"
    public static string default_encoding { get; }    // "UTF-8"
    public static string monospace_font_css { get; }  // "Noto Sans Mono CJK SC", "JetBrains Mono", monospace
    public static void apply_early_env ();            // Win32: 未设 GSK_RENDERER 则设 "cairo"
  }
}
```

### 3.2 `src/document/file-limits.vala`（WP-1）

```vala
namespace TextE {
  public class FileLimits : GLib.Object {
    public const int64 SOFT_MAX_BYTES = 8 * 1024 * 1024;
    public const int64 HARD_MAX_BYTES = 64 * 1024 * 1024;
    public const int MAX_LINE_LENGTH = 65536;
    public const int MAX_LINE_COUNT = 750000;
    public const int BINARY_SAMPLE_BYTES = 8 * 1024;
    public const int ENCODING_SAMPLE_BYTES = 64 * 1024;
    public const int HIGHLIGHT_MAX_BYTES = 2 * 1024 * 1024;

    public int64 soft_max_bytes { get; set; }
    public int64 hard_max_bytes { get; set; }
    public int max_line_length { get; set; }
    public int max_line_count { get; set; }

    public FileLimits ();
    public bool need_confirm (int64 size);   // SOFT < size <= HARD
    public bool too_large (int64 size);       // size > HARD
  }
}
```

### 3.3 `src/document/binary-detector.vala`（WP-1）

```vala
namespace TextE {
  public class BinaryDetector : GLib.Object {
    public BinaryDetector ();
    public bool looks_binary (uint8[] head, string? content_type);
    public static bool has_utf16_32_bom (uint8[] head);
  }
}
```

### 3.4 `src/document/encoding-detector.vala`（WP-1）

```vala
namespace TextE {
  public enum Confidence { HIGH, MEDIUM, LOW, NONE }

  public struct Detection {
    public string? charset;   // iconv 名；null = 无法判定
    public bool has_bom;
    public Confidence confidence;
  }

  public class EncodingDetector : GLib.Object {
    public EncodingDetector (bool use_uchardet);
    public Detection detect (uint8[] head, out string? bom_name);
    public bool decode (uint8[] data, string encoding, bool has_bom, out string text);
    public bool encode (string utf8_text, string encoding, bool bom, out uint8[] bytes);
    public string[] try_candidates (uint8[] head, out string[] partial);
  }
}
```

### 3.5 `src/document/encoding-table.vala`（WP-1）

```vala
namespace TextE {
  public class EncodingTable : GLib.Object {
    public static unowned string[] candidate_order ();
    public static unowned string[] common_encodings ();
    public static string display_name (string iconv_name);
  }
}
```

### 3.6 `src/document/file-loader.vala`（WP-1）

```vala
namespace TextE {
  public enum LoadOutcome {
    SUCCESS, BINARY_REJECTED, FILE_TOO_LARGE, NEED_CONFIRM, ENCODING_UNDETECTED, ERROR
  }

  public struct LoadResult {
    public LoadOutcome outcome;
    public string encoding;
    public bool has_bom;
    public string newline_type;   // "lf"|"crlf"|"cr"
    public string text;           // SUCCESS 时有效（UTF-8）
    public int64 file_size;
    public string? content_type;
    public string? detail;
  }

  public class FileLoader : GLib.Object {
    public FileLoader (FileLimits limits, EncodingDetector enc, BinaryDetector bin);
    public async LoadResult probe_and_read (GLib.File file,
                                            string? forced_encoding,
                                            Cancellable? cancellable);
    public async LoadResult read_confirmed (GLib.File file,
                                            string? chosen_encoding,
                                            Cancellable? cancellable);
  }
}
```

**契约**：`probe_and_read` 只读采样头（`max(HARD? 不读全文; ENCODING_SAMPLE/BINARY_SAMPLE)`），返回 `NEED_CONFIRM` 时**不读全文**；`read_confirmed` 才读全文解码。返回 `SUCCESS` 的 `result.text` 由调用方写入 `Document.buffer`。

### 3.7 `src/document/document.vala`（WP-1）—— **持有 GtkSource.Buffer（组合，非子类）**

```vala
namespace TextE {
  public class Document : GLib.Object {
    public GtkSource.Buffer buffer { get; }     // 显示/高亮宿主（视图挂在它上面）
    public GLib.File? file { get; private set; }
    public string encoding { get; private set; }
    public bool has_bom { get; private set; }
    public string newline_type { get; private set; }  // "lf"|"crlf"|"cr"
    public string? content_type { get; private set; }
    public bool externally_modified { get; private set; }
    public FileLimits limits { get; }

    public Document (FileLimits? limits = null);       // 空文档 UTF-8/LF/无BOM；buffer.enable_undo = true

    public void apply_load (TextE.LoadResult result);  // buffer.text = result.text; 记录编码/换行/BOM/content_type
    public void set_encoding (string encoding, bool has_bom);
    public void set_newline_type (string newline_type);
    public void set_file (GLib.File? file);
    public void set_externally_modified (bool value);

    public signal void encoding_changed ();
    public signal void newline_changed ();
  }
}
```
> 采用**组合**而非继承 `GtkSource.Buffer`：规避 Vala 对 GObject 带构造参数类（`gtk_source_buffer_new(table)`）子类化的坑；契约以 `Document.buffer` 暴露底层缓冲区。

### 3.8 `src/document/file-saver.vala`（WP-1）

```vala
namespace TextE {
  public class FileSaver : GLib.Object {
    public FileSaver (EncodingDetector enc);
    public async bool save_bytes (GLib.File target, uint8[] data,
                                  Cancellable? cancellable) throws GLib.Error;
    public async bool save_document (TextE.Document doc,
                                     GLib.File? target,
                                     string? override_encoding,
                                     bool? override_bom,
                                     string? override_newline,
                                     Cancellable? cancellable) throws GLib.Error;
  }
}
```
> 保存**不使用 GtkSource.FileSaver**：从 `doc.buffer.text` 取内容 → 换行转换 → `EncodingDetector.encode` → 原子写。

### 3.9 `src/source/language-support.vala`（WP-2）

```vala
namespace TextE {
  public class LanguageSupport : GLib.Object {
    public static GtkSource.LanguageManager language_manager { get; }  // get_default()
    public static GtkSource.StyleSchemeManager scheme_manager { get; }

    // 依据文件名扩展名 + content-type + 首行 shebang 猜语言；无法识别返回 null
    public static GtkSource.Language? guess (string? filename,
                                             string? content_type,
                                             string? first_line);

    // 浅/深 scheme；preferred_id 可覆盖（来自 GSettings），无效则回落默认
    public static GtkSource.StyleScheme? scheme_for (bool dark, string? preferred_id);

    public static unowned string[] default_light_scheme_ids (); // {"Adwaita", "classic", ...}
    public static unowned string[] default_dark_scheme_ids ();  // {"Adwaita-dark", "oblivion", ...}
  }
}
```

### 3.10 `src/source/source-view-factory.vala`（WP-2）

```vala
namespace TextE {
  public class SourceViewFactory : GLib.Object {
    // 创建并配置一个绑定到 document.buffer 的 GtkSource.View：
    //   monospace、show_line_numbers（按设置）、auto_indent、tab_width、highlight_current_line、字体族
    public static GtkSource.View create (TextE.Document document, GLib.Settings settings);
    public static void apply_defaults (GtkSource.View view, GLib.Settings settings);
  }
}
```

### 3.11 `src/source/highlight-controller.vala`（WP-2）

```vala
namespace TextE {
  public class HighlightController : GLib.Object {
    public HighlightController (GtkSource.View view,
                                TextE.Document document,
                                GLib.Settings settings);

    public bool enabled { get; set; }    // 映射到 document.buffer.highlight_syntax
    public bool dark { get; set; }       // 亮/暗（跟随 prefer-dark 或设置覆盖）
    public string? language_id { get; }  // 当前 GtkSource.Language id，未识别为 null

    // 依据来源自动设 language（filename/content_type/first_line），并刷新 scheme
    public void refresh_language (string? filename,
                                  string? content_type,
                                  string? first_line);
    public void apply_scheme ();         // 按 dark + 首选 scheme 设置 buffer.style_scheme

    // 大文件降级：超过阈值则关闭 highlight_syntax，并 emit 信号供状态栏提示
    public void update_for_size (int64 file_size, int max_line_length, int line_count);

    public signal void highlight_disabled_for_performance ();
    public signal void language_changed ();
  }
}
```

### 3.12 `src/ui/statusbar.vala`（WP-3）

```vala
namespace TextE {
  public class StatusBar : Gtk.Widget {
    public StatusBar ();
    public void bind (TextE.Document doc, Gtk.TextView view);  // 传 GtkSource.View（其子类）
    public void set_highlight_off_hint (bool off);
    public signal void encoding_clicked ();
    public signal void newline_clicked ();
  }
}
```

### 3.13 `src/ui/find-bar.vala`（WP-3）

```vala
namespace TextE {
  public class FindBar : Gtk.SearchBar {
    public FindBar ();
    public void attach (Gtk.TextView view);   // 传 GtkSource.View
    public void present_find ();
    public void present_replace ();
    public signal void closed ();
  }
}
```

### 3.14 `src/ui/encoding-dialog.vala`（WP-3）

```vala
namespace TextE {
  public class EncodingDialog : GLib.Object {
    public EncodingDialog (Gtk.Window? parent,
                           TextE.EncodingDetector detector,
                           uint8[] head,
                           string? current_encoding);
    public async string? choose ();
  }
}
```

### 3.15 `src/ui/confirm-dialogs.vala`（WP-3）

```vala
namespace TextE {
  public class Dialogs : GLib.Object {
    public enum UnsavedChoice { SAVE, DISCARD, CANCEL }
    public static async bool confirm_large_file (Gtk.Window? parent, int64 size);
    public static async void binary_rejected (Gtk.Window? parent, string filename);
    public static async void error (Gtk.Window? parent, string message);
    public static async UnsavedChoice confirm_unsaved (Gtk.Window? parent, string doc_title);
  }
}
```

### 3.16 `src/ui/settings-dialog.vala`（WP-3）

```vala
namespace TextE {
  public class SettingsDialog : Gtk.Window {
    public SettingsDialog (Gtk.Window? parent, GLib.Settings settings);
  }
}
```

### 3.17 `src/ui/menu.vala`（WP-3）

```vala
namespace TextE {
  public class MenuBuilder : GLib.Object {
    public static GLib.Menu build_main_menu ();
    public static GLib.Menu build_view_menu ();
    public static void install_actions (TextE.Application app, TextE.Window? win);
  }
}
```

### 3.18 `src/page.vala`（WP-3）

```vala
namespace TextE {
  public class Page : Gtk.Box {
    public TextE.Document document { get; }
    public GtkSource.View source_view { get; }        // 由 WP-2 SourceViewFactory 创建
    public TextE.HighlightController highlight { get; } // 由 WP-2
    public TextE.StatusBar status_bar { get; }
    public string title { get; }
    public bool has_unsaved_changes { get; }

    public Page (TextE.Document doc, TextE.FileLoader loader,
                 TextE.FileSaver saver, GLib.Settings settings);

    public async void open (GLib.File file);   // 编排：loader → 对话框 → document.apply_load → highlight.refresh_language/update_for_size → scheme
    public async bool save ();
    public async bool save_as ();
    public void focus_editor ();
    public void toggle_find ();
    public signal void title_changed ();
    public signal void modified_changed ();
  }
}
```

### 3.19 `src/window.vala`（WP-3）

```vala
namespace TextE {
  public class Window : Gtk.ApplicationWindow {
    public Window (TextE.Application app);       // Gtk.Notebook 承载多 Page
    public void open_file (GLib.File file);       // 打开为新标签（复用空标签）
    public TextE.Page new_untitled_page ();
    public TextE.Page? current_page { get; }
    public bool confirm_close_all ();
  }
}
```

### 3.20 `src/application.vala`（WP-3）

```vala
namespace TextE {
  public class Application : Gtk.Application {
    public Application ();                        // application_id = "org.texte.TextE"
    protected override void startup ();
    protected override void activate ();
    protected override void open (GLib.File[] files, string hint);
  }
}
```

### 3.21 `src/main.vala`（WP-3）

```vala
int main (string[] args) {
    TextE.Platform.apply_early_env ();
    var app = new TextE.Application ();
    return app.run (args);
}
```

### 3.22 模块间数据流（关键时序）

**打开文件**
```
Application.open(files) → Window.open_file(file) → Page(doc)
  → Page.open(file) → FileLoader.probe_and_read(file, null)        [自建层]
      ├ BINARY_REJECTED   → Dialogs.binary_rejected → 结束
      ├ FILE_TOO_LARGE    → Dialogs.error → 结束
      ├ NEED_CONFIRM      → Dialogs.confirm_large_file → 是: read_confirmed → 继续；否: 结束
      ├ ENCODING_UNDETECTED → EncodingDialog.choose → read_confirmed(chosen) → 继续
      └ SUCCESS           → 继续
  → Document.apply_load(result); Document.set_file(file)           [自建层写入 buffer.text]
  → HighlightController.refresh_language(basename, content_type, first_line)  [WP-2 sets buffer.language]
  → HighlightController.update_for_size(size, max_line_len, line_count)       [大文件降级]
  → HighlightController.apply_scheme()                                        [WP-2 sets style_scheme]
  → StatusBar.bind(doc, source_view)
```

**编辑 / 高亮**
```
GtkSource.Buffer 的 "changed"/"insert-text"/"delete-range"
  → Page 更新状态栏/修改标记（GSV 自行做增量高亮，无需手动重高亮规则）
滚动 → StatusBar 无需处理；GSV 自绘
光标移动 → StatusBar 更新行列/选区
```

**保存**
```
Page.save() → FileSaver.save_document(doc, doc.file, null, null, null)   [自建层]
  → doc.buffer.text → 换行转换 → EncodingDetector.encode → save_bytes(原子写)
  → doc.set_file / 清标记 → title_changed/modified_changed
另存为：FileDialog 选路径+编码/换行/BOM → save_document(override_*)
```

**切换编码（重新打开）**
```
StatusBar.encoding_clicked → Page 菜单 → 编码 E
  → 若有未保存修改: Dialogs.confirm_unsaved
  → FileLoader.probe_and_read(file, forced=E) → Document.apply_load
  → HighlightController.refresh_language(...)（content-type 可能随重开变化）
```

---

## 4. 文件所有权映射（4 个工作包，路径精确固定）

> 规则：**每个文件只有一个所有者**。下列路径即**精确源文件清单**，WP-4 可据此**先行**写好全部 `meson.build`，无需等待其他包。
> **并行纪律（强制）**：只有 **WP-4** 执行 `git` 命令、写 `meson.build`/`meson_options.txt`/`COPYING`/`README.md`/`PRIVACY.md`/`.gitignore`/`po/**`/`tests/integration/**`；其他包**只写自己独占的文件**，**不得改动他人文件**，不得 `git init/add/commit`。
>
> **实施状态（2026-12-07）**：仓库已初始化（`main`），M1–M4 已按本计划完成并入库；下列工作包划分保留为交付记录。最终测试见 `docs/TEST-REPORT.md`。

### WP-1 · 文档核心与编码/IO（Document Core & Encoding/IO）
**职责**：文件加载/保存、编码识别与转换、二进制判定、大文件限值。纯逻辑，可无 GUI 单元测试。

**独占文件（精确清单）**
```
src/document/document.vala
src/document/file-loader.vala
src/document/file-saver.vala
src/document/binary-detector.vala
src/document/encoding-detector.vala
src/document/encoding-table.vala
src/document/file-limits.vala
vapi/uchardet.vapi
tests/test-encoding.vala
tests/test-binary.vala
tests/test-convert.vala
tests/data/encoding/gbk.txt
tests/data/encoding/gb18030.txt
tests/data/encoding/big5.txt
tests/data/encoding/shift-jis.txt
tests/data/encoding/euc-kr.txt
tests/data/encoding/latin1.txt
tests/data/encoding/utf8.txt
tests/data/encoding/utf8-bom.txt
tests/data/encoding/utf16le-bom.txt
tests/data/encoding/utf16be-bom.txt
tests/data/encoding/utf32le-bom.txt
tests/data/encoding/ascii.txt
tests/data/binary/elf-head.bin
tests/data/binary/png-head.bin
tests/data/binary/zip-head.bin
tests/data/binary/random.bin
tests/data/binary/text-with-nul.bin
```

### WP-2 · GtkSourceView5 集成（GtkSourceView5 Integration）
**职责**：语言识别（LanguageManager）、scheme 管理（亮/暗）、视图工厂（配置 `GtkSource.View`）、大文件高亮降级、与自建文档层的对接（在 `Document.buffer` 上设 language/scheme/highlight_syntax）。**不写 loader/saver**（那是 WP-1）。

**独占文件（精确清单）**
```
src/source/language-support.vala
src/source/source-view-factory.vala
src/source/highlight-controller.vala
tests/test-highlight.vala
```

### WP-3 · 应用外壳与 UI（App Shell & UI）
**职责**：Application/Window/Page（含多标签 `Gtk.Notebook`）、状态栏、查找替换条、编码/设置/确认对话框、菜单、平台封装、CSS 与数据资源、GSettings schema、桌面/图标元数据。

**独占文件（精确清单）**
```
src/main.vala
src/application.vala
src/window.vala
src/page.vala
src/platform.vala
src/ui/statusbar.vala
src/ui/find-bar.vala
src/ui/encoding-dialog.vala
src/ui/settings-dialog.vala
src/ui/confirm-dialogs.vala
src/ui/menu.vala
data/style.css
data/resources.gresource.xml
data/org.texte.TextE.gschema.xml
data/org.texte.TextE.desktop.in
data/org.texte.TextE.metainfo.xml
data/icons/org.texte.TextE.svg
tests/test-ui-smoke.md
```

### WP-4 · 构建 / 工程基座 / 集成测试（Build & Test Infrastructure）
**职责**：所有 Meson 构建文件、gettext、GResource/schema 编译接线、vapi 目录（含 GSV5 vapi 兜底）、git init 与提交节奏、集成测试脚本与文档、许可证/README/.gitignore。

**独占文件（精确清单）**
```
meson.build
meson_options.txt
src/meson.build
data/meson.build
po/meson.build
po/POTFILES.in
po/LINGUAS
po/en.po
tests/meson.build
tests/integration/run-linux.sh
tests/integration/run-wine.sh
tests/integration/gen-large.sh
tests/integration/README.md
COPYING
README.md
PRIVACY.md
.gitignore
(仅在发行版缺 gtksourceview-5.vapi 时才需要) vapi/gtksourceview-5.vapi
```

### 4.1 共享文件与唯一归属（其他包只读）

| 共享/关键文件 | 唯一所有者 | 其他包 |
|---|---|---|
| `src/main.vala`、`src/application.vala`（app 入口） | WP-3 | 只读 |
| 全部 `meson.build` / `meson_options.txt` | WP-4 | 只读（新增文件须先在本 PLAN 登记） |
| `data/**` | WP-3 | 只读 |
| `vapi/uchardet.vapi` | WP-1 | 只读 |
| `vapi/gtksourceview-5.vapi`（若兜底需要） | WP-4 | 只读 |
| `po/**`、`COPYING`、`README.md`、`PRIVACY.md`、`.gitignore` | WP-4 | 只读 |
| `tests/data/**` | WP-1 | 只读 |

### 4.2 并行依赖关系与开工顺序

```
WP-4 ──(M1 先产出构建骨架 + vapi 接线 + 空 stub 清单)──► 解锁全体编译
WP-1 ──(无前置；依赖 GtkSource.Buffer 类型)──┐
WP-2 ──(依赖 WP-1 的 Document 类型，接口已冻结)──┤  可并行编码
WP-3 ──(依赖 WP-1/WP-2 接口，已冻结)──┘  M2/M3 联调
```
- **契约先行**：接口见第 3 节已冻结；WP-3 可基于最小 stub 先写 UI；WP-1/WP-2 完成后替换真实实现，无需改 UI。
- **构建唯一写者**：新增源文件先登记本表，由 WP-4 更新 `src/meson.build` 与 `tests/meson.build`。

---

## 5. 构建方案（Meson）

### 5.1 目录结构

```
TextE/
├── meson.build / meson_options.txt        [WP-4]
├── COPYING / README.md / PRIVACY.md / .gitignore  [WP-4]
├── src/
│   ├── meson.build                        [WP-4]  # executable('texte', 全部源, deps, gresource)
│   ├── main.vala application.vala window.vala page.vala platform.vala  [WP-3]
│   ├── ui/*.vala                          [WP-3]
│   ├── source/*.vala                      [WP-2]
│   └── document/*.vala                    [WP-1]
├── data/ (style.css / *.gresource.xml / *.gschema.xml / *.desktop.in / *.metainfo.xml / icons/)  [WP-3]
│   └── meson.build                        [WP-4]
├── vapi/uchardet.vapi                     [WP-1]
├── po/                                    [WP-4]
└── tests/ (test-*.vala, data/, integration/)  [WP-1/2/4]
```

### 5.2 构建要点

- **根 `meson.build`（WP-4）**：`project('texte','vala','c', version:'0.1.0', meson_version:'>=1.2')`；import `gnome`、`i18n`；`gtk4>=4.10`、`glib-2.0>=2.76`、`gio-2.0`、`gmodule-2.0`、**`gtksourceview-5 >= 5.10`（required: true）**；`uchardet_dep = dependency('uchardet', version:'>=0.0.8', required:false)`；`subdir('data') / subdir('src') / subdir('po') / subdir('tests')`。
- **`uchardet` 降级条件（实际实现）**：仅当 `-Duchardet=true`、库存在且 `vapi/uchardet.vapi` 存在时启用；否则定义 `UCHARDI=0`，编码识别退化为候选编码试解码。这样避免 `--pkg uchardet` 缺 vapi 时阻断整个 Vala 编译单元。
- **`src/meson.build`（WP-4）**：`files()` 汇总下列全部 Vala 源（路径见 §4/§8），`gnome.compile_resources(... source_dir:'../data')`，`executable('texte', sources + gresource, dependencies:[gtk_dep, glib_dep, gio_dep, gmodule_dep, gsv_dep, uchardet_dep])`；`vala_args: ['--target-glib=2.76']` 与 `--vapidir=vapi` 在根 `add_project_arguments` 注入。
- **vendor vapi**：`vapi_dir = meson.current_source_dir() / 'vapi'`；`add_project_arguments('--vapidir=' + vapi_dir, language:'vala')`。`uchardet.vapi` 由 WP-1 提供。
- **uchardet 可选**：`meson_options.txt` 增 `option('uchardet', type:'boolean', value:true)`；未找到库时编进 `-DUCHARDI=0`，`EncodingDetector` 走候选回退。
- **GResource**：`src/meson.build` 内 `gnome.compile_resources('texte-resources', '../data/resources.gresource.xml', source_dir:'../data', c_name:'texte')`；CSS 资源 `/org/texte/TextE/style.css` 在 `Application.startup` 用 `Gtk.CssProvider.load_from_resource()` 加载。GSV5 的 syntax scheme 走 `StyleSchemeManager`，**不打包进 gresource**（用系统内置 scheme，见 §5.3/SPEC FR-9）。
- **GSettings**：`data/meson.build` 用 `gnome.compile_schemas()`；`install_data` 安装 `org.texte.TextE.gschema.xml` 到 `$datadir/glib-2.0/schemas`；开发期 `GSETTINGS_SCHEMA_DIR=build/data`。schema id `org.texte.TextE`。
- **desktop/metainfo/icon**：`i18n.merge_file()` + `desktop-file-validate`；`glib-compile-schemas` 在安装脚本执行。
- **gettext**：`i18n.gettext('texte')`，`po/POTFILES.in` 列全部含 `_()` 的源；`LINGUAS` 可先空（源码串中文→无翻译即显示中文），预留 `en.po`。
- **构建/运行**：`meson setup build --buildtype=release && ninja -C build`；`meson test -C build`；运行 `GSETTINGS_SCHEMA_DIR=build/data ./build/src/texte`。

### 5.3 GtkSourceView5 的 Vala vapi 来源结论（重要）

- **Linux/Arch（本期主目标）**：`gtksourceview5` 系统包会安装 `/usr/share/vala/vapi/gtksourceview-5.vapi`（Vala 的第二 vapi 搜索路径 `/usr/share/vala/vapi` 自动可见）。因此 **Linux 上通常无需 vendor**，`valac --pkg gtksourceview-5` 可直接用。
- **兜底（仅当某环境 vapi 缺失）**：由 **WP-4** 负责生成/放置 `vapi/gtksourceview-5.vapi`（用 `vapigen` 从 `/usr/share/gir-1.0/GtkSource-5.gir` 生成，或从打包源取），并通过既有 `--vapidir=vapi` 生效。该文件归 **WP-4**（`vapi/uchardet.vapi` 仍归 WP-1，二者不冲突）。
- **动作**：WP-4 在 M1 第一步执行 `pkg-config --modversion gtksourceview-5` 与 `ls /usr/share/vala/vapi/gtksourceview-5.vapi` 确认；缺失才创建兜底文件并在 README 记录。

---

## 6. 里程碑

> **实施状态（2026-12-07）**：M1–M4 已按序完成并入库。M4 最终复测结果为 T1–T13：11 PASS / 0 FAIL / 2 部分通过（T10 IME 环境限制、T12 内存绝对基线观察项），详见 `docs/TEST-REPORT.md` §8。本节保留原始里程碑定义与退出标准。

### M1 · 骨架可编译运行
- **交付**：WP-4 完成全部 `meson.build`/`meson_options.txt`/`po`/`tests` 基座、`--vapidir`/GSV5 依赖接线并确认 vapi 来源；WP-3 完成 `main/application/window/page(空)`/`platform` + 最小菜单 + CSS + 空 CSD 窗口（含 `Gtk.Notebook` 骨架）；WP-1、WP-2 提供**可编译的空类 stub**（签名同第 3 节）。
- **退出标准**：`meson setup build && ninja -C build` 零错误；niri/Wayland 启动出窗口，标题栏/菜单/CSS 生效。T1、T2 通过。

### M2 · 核心编辑 + 文件 IO + 编码 + GSV5 基础显示
- **交付**：WP-1 全部完成（Document/FileLoader/FileSaver/BinaryDetector/EncodingDetector/EncodingTable/FileLimits）+ 单元测试；WP-3 完成 Page 的 open/save/save_as、二进制/大文件/编码对话框编排、状态栏、退出未保存确认；WP-2 完成 `SourceViewFactory` 基本视图 + `HighlightController` 基础（language 识别 + scheme）；`GtkSource.View` 能显示文本。
- **退出标准**：可新建/打开/编辑/保存/另存为；各编码样例正确；二进制拒绝；大文件阈值；状态栏正确；基础语法着色可见。T3、T4、T5、T7、T8、T10 通过。

### M3 · UI 完整 + 多标签 + 高亮完善
- **交付**：WP-2 完成 `LanguageSupport` 全量语言猜测 + scheme 亮/暗跟随 + 大文件降级 + `HighlightController` 完整；WP-3 完成查找替换条、**多标签（Gtk.Notebook 全功能）**、设置对话框、亮暗主题切换、视图选项（自动换行/行号/缩放）、关于对话框。
- **退出标准**：各语言着色、纯文本可读、高亮开关、亮暗 scheme 切换；查找替换、多标签、设置持久化正常。T6、T9、T11 通过。

### M4 · 全链路测试
- **交付**：WP-4 集成脚本（`run-linux.sh`、`run-wine.sh`、`gen-large.sh`、`README.md`）；执行全量测试矩阵；性能/内存实测；Wine/Windows 路线说明文档。
- **测试清单（逐项，对应 SPEC §8）**：
  1. **构建**：`meson setup build --buildtype=release` + `ninja -C build` 零错误；`meson test -C build` 全绿。
  2. **Wayland 运行**：niri 下建窗、CSD、菜单、`Gtk.FileDialog`（portal）、查找条定位。
  3. **各编码样例**：UTF-8/UTF-8-BOM/UTF-16LE-BE/UTF-32LE/GBK/GB18030/Big5/Shift-JIS/EUC-KR/Latin-1/ASCII 正确显示；短文本不崩溃。
  4. **二进制拦截弹窗**：ELF/PNG/ZIP/文本夹 NUL → 弹窗拒绝；UTF-16 文本不误杀。
  5. **大文件**：>64 MiB 拒绝；8–64 MiB 确认；单行 >65536 关高亮并提示；不截断。
  6. **查找替换**：查找/上一个/替换/全部替换/大小写；可撤销。
  7. **保存/另存为**：UTF-16/GBK 保存后编码保持；另存为改编码/换行/BOM；原子写；未保存确认。
  8. **多标签**：多文件为多标签；切换互不干扰；关闭未保存标签确认；关闭最后一个标签行为一致。
  9. **GSV5 高亮**：各语言着色、纯文本可读、开关、亮暗 scheme 跟随；确认加载走自建 FileLoader（非 GSV loader）。
  10. **性能**：冷启动 ≤1s、10 MiB 加载 ≤1s、编码检测 <5ms、二进制 <1ms、RSS 符合 NFR。
  11. **Wine（说明性）**：仅“路线文档”：Wine 只测 PE（MSYS2 构建产物）、仅功能冒烟、渲染/IME/DPI 需真机；本机无 mingw GTK4，不实际构建。
- **退出标准**：T1–T13 全部勾选通过（或明确记录不适用项及原因）。

---

## 7. 风险登记

| 风险 | 等级 | 影响 | 缓解 |
|---|---|---|---|
| `gtksourceview5` 未装/安装失败 | 中 | 无法编译/高亮 | 另一 Agent 并行安装；WP-4 M1 先验证 `pkg-config`；失败则暂停并上报 |
| GSV5 vapi 缺失（某些环境） | 低 | 无法编译 | Arch 包自带；缺失时 WP-4 用 `vapigen` 生成到 `vapi/gtksourceview-5.vapi` |
| 误用 GSV 自带 FileLoader 导致二进制误判 | 中 | 数据安全/卡死 | 明确边界：加载/编码/二进制全部走自建层（§2、§3.22） |
| GSV5 大文件/超长行高亮吃 CPU | 中 | 卡顿 | `HighlightController.update_for_size` 降级 + 状态栏提示；阈值可配 |
| 纯 GTK4 主题与 GSV5 scheme 观感不一致 | 低 | 视觉割裂 | 选内置 `Adwaita`/`Adwaita-dark` 与 GTK 主题对齐；CSS 微调 |
| uchardet 短文本误判 | 中 | 显示乱码 | 四步流水线 + 手动切换 + 状态栏显式编码；默认 UTF-8 |
| GtkTextView/GSV 超长行 O(n²) | 中 | 卡死 | 阈值确认 + 超长行关高亮；不做超长行专用视图（已知限制） |
| 大文件装载内存峰值 | 中 | 内存翻倍 | 单次解码、峰值 ≤2×、及时释放；阈值拒绝 |
| uchardet vapi 指针类型告警 | 低 | 编译噪音 | vendor 干净 vapi，必要时改 `cname` |
| GTK4 vapi 滞后（4.24 新 API 不可见） | 低 | 个别 API 不可用 | 只用 ≤4.22 API |
| 默认等宽字体落到“宋体” | 低 | 中文等宽难看 | CSS/视图显式字体族 `Noto Sans Mono CJK SC` 等 |
| Wine 无法运行 Linux ELF | 高（认知） | 误把 Wine 当兼容结论 | 文档明确“Wine 只测 PE、真机验证”；本期不做 Windows 构建 |
| GPLv3 合规（uchardet/第三方） | 低 | 许可证争议 | SPDX GPL-3.0-or-later + uchardet 按 GPL-2.0-or-later 注明；不复制 GPLv2-only 代码 |
| 并行开发构建文件冲突 | 中 | 合并冲突 | 所有 `meson.build` 由 WP-4 独占；新增文件先登记再改构建；仅 WP-4 跑 git |

---

## 8. 附录：完整文件清单（供 WP-4 写 `src/meson.build`/`tests/meson.build`）

**Vala 源（编译进 `texte` executable，按包）**
```
WP-3: src/main.vala src/application.vala src/window.vala src/page.vala src/platform.vala
      src/ui/statusbar.vala src/ui/find-bar.vala src/ui/encoding-dialog.vala
      src/ui/settings-dialog.vala src/ui/confirm-dialogs.vala src/ui/menu.vala
WP-2: src/source/language-support.vala src/source/source-view-factory.vala
      src/source/highlight-controller.vala
WP-1: src/document/document.vala src/document/file-loader.vala src/document/file-saver.vala
      src/document/binary-detector.vala src/document/encoding-detector.vala
      src/document/encoding-table.vala src/document/file-limits.vala
资源: data/resources.gresource.xml (→ data/style.css 等)
```
**测试（`tests/meson.build` 注册为 `test()`）**
```
test-encoding  : tests/test-encoding.vala   [WP-1]
test-binary    : tests/test-binary.vala     [WP-1]
test-convert   : tests/test-convert.vala    [WP-1]
test-highlight : tests/test-highlight.vala  [WP-2]
```

*（PLAN 结束）*
