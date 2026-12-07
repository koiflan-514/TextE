# TextE M4 全链路测试报告

> 测试负责人：M4 全链路测试 Agent
> 被测版本：git HEAD `8f7010a`（首轮，工作区干净）
> 测试日期：2026-12-03
> 环境：Arch Linux / Wayland（niri）、GTK 4.24.2、GtkSourceView5 5.22.0、libuchardet 0.0.8、Vala 0.56.19、Meson 1.12.1、Ninja 1.13.2
> 依据：`docs/SPEC.md` §8 测试矩阵 T1–T13、`docs/PLAN.md` §6 M4 清单
> 方法：清零重建 + 真实 GUI 驱动（`gdbus org.gtk.Actions` + `niri msg`）、真实 WP-1 代码字节级 harness、隔离 GSettings、实测性能。所有临时产物位于 `/tmp/opencode/texte-m4/`。

> **修订记录**：本报告首轮测试对象为 `8f7010a`（2026-12-03，见 §1–§7，**不改写**）。首轮 5 个缺陷修复入库后，于 **HEAD `afc784b`（2026-12-04）执行最终复测**，逐项关闭证据与 T1–T13 最终判定见 **§8**。
>
> **归档说明（2026-12-07）**：最终复测对象为 `afc784b`；其后 `57b5a0e` 仅提交本报告的最终结论，代码未变。文档同步提交不改变本报告的测试结论。

---

## 1. 总体结论

- **测试矩阵 T1–T13：10 项 PASS、1 项 FAIL（T9）、2 项部分通过（T10 IME 未验证、T12 内存基线存疑）**；功能性缺陷集中在自建二进制判定层，数据安全无风险。
- **共发现 5 个缺陷**（1 高 / 1 中 / 3 低），**最严重**：`src/document/binary-detector.vala` 的 MIME 否决把 `application/json`、`text/javascript`、`text/x-python`、`text/x-shellscript` 等**正常文本类型误判为二进制并拒绝打开**，导致 `.json/.py/.js/.sh` 文件**完全无法打开**（违反 AC-9.1 / FR-2）。
- **通过率（自动化断言）**：WP-1 内核 harness 首轮 **56/60**（4 项 FAIL 中：D2 长行确认、D3 EUC-KR 标签为真问题；另 2 项为测试用例设计缺陷，已用 harness2 修正并复测通过）；GUI 结构/多标签 14 项断言全过；GSettings 4/4；T6/T10 引擎级断言全过；性能全部达标（冷启动中位 **95 ms**、编码检测 **0.205 ms**、二进制判定 **0.056 ms**、64 MiB 加载 **610 ms**）。
- **构建**：清零重建 `meson setup --buildtype=release` + `ninja` 72/72 + `meson test` 5/5 全绿。

---

## 2. 逐项结果（T1–T13）

### T1 构建 — ✅ PASS
- 清零重建（`/tmp/opencode/texte-m4/build-t1`，`--buildtype=release`）：`meson setup` 成功（13 targets）；`ninja` **72/72** 无错误（仅编译告警）；`meson test` **5/5 OK**（validate-desktop-file、test-binary、test-encoding、test-convert、test-highlight）。
- 证据：`/tmp/opencode/texte-m4/t1-{setup,ninja,test}.log`。

### T2 Wayland 运行（建窗/CSD/菜单/FileDialog/单实例） — ✅ PASS
- 空启动即建窗，标题 `未命名 1 — TextE`；`niri msg windows` 中出现 `App ID: org.texte.TextE`（CSD 已映射）。
- 单实例：带文件参数二次启动 → 进程数仍为 1、窗口数 1，已有窗口标题变为 `utf8.txt — TextE`（AC-1.3 交付语义正确）。
- `about` 动作可弹出关于对话框；全程 stderr **无 CRITICAL/断言**（仅有 `Gtk-WARNING: No IM module matching GTK_IM_MODULE=` 环境告警，见 §5）。
- 文件对话框：源码使用 `Gtk.FileDialog`（`page.vala:457`、`window.vala:584`），未用弃用的 `Gtk.FileChooserDialog`；XDG Portal 服务可 Ping（`org.freedesktop.portal.Desktop` 在线），portal 可用。**portal 交互点击本身为人工项**（脚本无法点选）。
- 证据：`/tmp/opencode/texte-m4/gui-test-out.txt`、`iso-t9.log` 等。

### T3 编码样例（12 个 + 短文本 + 检测耗时） — ✅ PASS（附 1 处标签提示）
用真实 WP-1 代码（`FileLoader`/`EncodingDetector`）打开 `tests/data/encoding/` 全部 12 个样例，验证「打开→解码正确→以原编码重编码字节一致→另存为 UTF-8 内容一致」四重判据：

| 样例 | 识别编码 | 内容正确 | 原字节往返 | 另存 UTF-8 一致 |
|---|---|---|---|---|
| gbk.txt | GB18030 | ✔ 中文… | ✔ 74B 全等 | ✔ |
| gb18030.txt | GB18030 | ✔ | ✔ | ✔ |
| big5.txt | BIG5 | ✔ 中文編碼… | ✔ | ✔ |
| shift-jis.txt | SHIFT_JIS | ✔ 日本語 | ✔ | ✔ |
| euc-kr.txt | **UHC**（见下） | ✔ 한국어 | ✔ | ✔ |
| latin1.txt | ISO-8859-1 | ✔ Café | ✔ | ✔ |
| utf8.txt | UTF-8 | ✔ | ✔ | ✔ |
| utf8-bom.txt | UTF-8(BOM) | ✔ | ✔ 含 EF BB BF | ✔ |
| utf16le-bom.txt | UTF-16LE(BOM) | ✔ | ✔ FF FE | ✔ |
| utf16be-bom.txt | UTF-16BE(BOM) | ✔ | ✔ FE FF | ✔ |
| utf32le-bom.txt | UTF-32LE(BOM) | ✔ | ✔ FF FE 00 00 | ✔ |
| ascii.txt | UTF-8 | ✔ | ✔ | ✔ |

- **短文本 <32B**（6 字节 GBK 片段）：不崩溃，回退 UTF-8 打开（AC-3.3 满足）。
- **NFR-3 编码检测**：64 KiB 采样均摊 **0.205 ms**（< 5 ms，AC-3.4 满足）。
- **AC-3.1/3.2/3.3/3.4 均满足**。唯一提示：EUC-KR 样例被 uchardet 识别为 `UHC`（微软 UHC = CP949/EUC-KR 家族），解码与往返均正确，但状态栏会显示 `UHC` 而非 `EUC-KR`（见 §4 缺陷 D3，低）。

### T4 二进制拦截（ELF/PNG/ZIP/随机/夹 NUL/系统 gcc + UTF-16 不误杀） — ✅ PASS
- `elf-head.bin`/`png-head.bin`/`zip-head.bin`/`random.bin`/`text-with-nul.bin`/`/usr/bin/gcc` 全部返回 `BINARY_REJECTED`，提示文案「该文件疑似二进制文件，TextE 不支持编辑」。
- UTF-16LE-BOM 文本**不**被误判（返回 SUCCESS）。
- **NFR-4 二进制判定**：8 KiB 采样均摊 **0.0564 ms**（< 1 ms，AC-5.5 满足）。
- 注意：拦截逻辑本身正确，但**同一 MIME 否决名单过度宽泛导致文本误杀**（见 D1），该问题在 T9 暴露。

### T5 大文件策略 — ✅ PASS（附 1 处确认框缺失缺陷 D2）
| 样例 | 期望 | 实测 |
|---|---|---|
| 65 MiB (68,157,440B) | 立即拒绝 | `FILE_TOO_LARGE` ✔ |
| 64 MiB (67,108,864B) | 确认后加载 | `NEED_CONFIRM` ✔ |
| 16 MiB | 确认后加载 | `NEED_CONFIRM` ✔；确认后加载 16,777,216B 文本无截断 |
| 8 MiB（=SOFT 边界） | 直接加载 | `SUCCESS` 直接加载，文本 8,388,608B 无截断 ✔ |
| longline（单行 200,000 字符） | 确认后加载 + 关高亮 | **确认框缺失**（`SUCCESS` 直接加载，见 D2）；加载文本 200,001B、最长行 200,000 → 高亮降级 ✔ |
| manylines（760,000 行） | 确认后关高亮 | 加载 760,001 行、含末行 `L760000`（无截断）→ 行数>750000 高亮降级 ✔ |
| 64 MiB 全量确认加载 | 无截断 | 文本 67,108,864B 全等，载入 610 ms ✔ |
- **AC-6.1/6.2/6.4 满足**；**AC-6.3 的「确认后打开」缺失**（D2，中）；AC-6.3 的「高亮自动关闭」满足。
- **NFR-5**：8 MiB 加载 54.7 ms、16 MiB 110 ms、64 MiB 610 ms → 1 MiB/10 MiB 远低于 200 ms/1 s。

### T6 查找替换 — ✅ PASS（引擎级）
- 通过 GtkSource `SearchContext`（FindBar 所用同一 API）验证：循环查找命中全部 4 处（6 次 forward 全部命中并回绕）；大小写开关 CS(ALPHA)=未命中 / CI=命中；`begin_user_action + replace_all + end_user_action` 全部替换 4 处并**单次撤销即完整还原**（AC-8.1/8.2/8.3）。
- AC-8.4（顶部内嵌 `Gtk.SearchBar` 浮层）由源码确认（`find-bar.vala` 使用 `Gtk.SearchBar`，非全局坐标）。
- 说明：本机 niri 下 `wtype` 虚拟键盘注入无法送达 GTK（rc=0 但无按键事件），故 T6 采用引擎级真实验证而非 UI 键盘驱动；FindBar UI 与引擎的接线为薄封装（`find_next/replace_all` 直接调用 `SearchContext`），已代码核对。

### T7 保存/另存为/原子写/未保存保护 — ✅ PASS
- **UTF-16LE 保持**：打开 utf16le-bom → 修改文本 → 保存，输出仍 `FF FE` BOM、`UTF-16LE`、含修改内容 ✔（AC-10.1）。
- **GBK 保持**：打开 gbk → 修改 → 保存，输出可被 GBK 解码含中文且**非 UTF-8**（未静默转码）✔（AC-10.2）。
- **另存为改编码/换行/BOM**：多行文本另存为 `UTF-16LE + CRLF + BOM` → 字节 `FF FE`、解码含 `\r\n` ✔（AC-10.3）。
- **原子写/失败不损坏原文件**：以不可转换编码（ASCII）保存含中文文档 → 编码阶段报错抛异常、目标原文件字节不变；保存到不存在目录 → 报错；替换已有文件 → 完整替换 ✔（AC-10.4）。
- **CRLF 保持**：打开 CRLF 文件保存后仍为 CRLF ✔（AC-11.1/11.2 语义）。
- **GUI 端到端（真实应用）**：`win.newline-set::crlf`（标题出现 `*`）→ `win.save` → 磁盘字节变 **CRLF** 且 UTF-8 中文保持；GBK 文件 GUI 保存后仍 **GBK**（非 UTF-8）。**未保存关闭确认**：修改（`*uc.txt`）后 `win.close-tab` → 弹出确认对话框（`App ID: texte` 窗口 0→1）✔（AC-10.5/13.2）。说明：经 `app.*` 外部 D-Bus 转发调用 string 参数动作存在首次初始化怪象（见 D5），故 E2E 在修改前先执行一次窗口动作；UI 状态栏菜单走 `win.*` 直连不受影响。

### T8 多标签 — ✅ PASS
- 打开 gbk.txt 与 utf8.txt 为两标签，标题分别为 `gbk.txt — TextE` / `utf8.txt — TextE`；连续 `next-tab` 在两标题间交替 → 两个独立文档、切换互不干扰（AC-13.1/13.3）。
- 连续关闭标签至最后，自动保留一个空白 `未命名 N` 标签、窗口不崩溃（AC-13.4）。
- 证据：`gui-iso.sh` 输出 T8 PASS。

### T9 GtkSourceView5 高亮 — ❌ FAIL（受 D1 影响）
- **语言识别正确**：`GtkSource.LanguageManager.guess_language` 对 `.json/.py/.c/.md/.sh/.js/.css/.yaml/.diff/.xml/.ini/.vala` 共 13/14 正确；`Makefile` 由 `LanguageSupport.guess` 的 glob 兜底命中（`test-highlight` 已断言 json→json、python→python3、js→js、c→c、markdown→markdown、sh→sh、xml→xml、ini→ini、css→css、yaml→yaml、diff→diff、vala→vala、Makefile→makefile、Dockerfile→docker，meson test 全绿）。
- **纯文本**（无扩展名）→ language=null、纯文本显示 ✔；**高亮开关** `highlight_syntax` 通断 ✔；**亮/暗 scheme** `Adwaita`/`Adwaita-dark` 均存在并可应用到 buffer ✔。
- **加载走自建 FileLoader**：全仓 `src/` 仅注释提及 `GtkSource.FileLoader/FileSaver`，无任何调用；`FileSaver` 用 `GFile.replace_contents` ✔（AC-9.6）。
- **致命问题**：通过真实应用打开语言样例，`.c/.md/.css/.xml/.yaml` 正常打开；但 **`.json/.py/.sh`（及 `.js`）被误判为二进制而拒绝打开**（见 D1），故 AC-9.1 对 json/py/js/sh **不满足**，T9 判 FAIL。此为自建二进制判定缺陷，非高亮引擎缺陷。

### T10 编辑基础（撤销/重做/未保存标记/IME） — ⚠️ 部分 PASS
- **撤销/重做**：3 次插入后连续 3 次撤销回到空、再 3 次重做复原（多级正确）✔（AC-7.1 内核）。
- **未保存标记**：buffer 修改标记正确翻转；GUI 中 `win.newline-set` 后标题前缀出现 `*`、保存后消失 ✔（AC-7.3）。
- **IME（fcitx5 / text-input-v3）**：本环境 `GTK_IM_MODULE` 为空且无可用输入法注入通道，**未能实测中文预编辑**；源码使用标准 GTK4 `GtkSource.View`（默认 text-input-v3），未见异常。该项 **未验证（环境限制）**，非失败。

### T11 状态栏 / 多标签 / 设置 / 关于 — ✅ PASS（状态栏视觉为人工）
- **GSettings 持久化（隔离 keyfile 后端，绝不污染真实 dconf）**：默认值合理（UTF-8 无 BOM、自动换行开、高亮开、行号关、scheme 跟随系统）；修改 行号/字号/tab宽度/自动换行/高亮/主题/默认编码/默认换行 后**跨进程重读全部保持**；schema 已安装（无 "not installed"）；非法枚举被拒绝。4/4 断言通过。
- 多标签见 T8。
- 状态栏（行/列、编码、换行、选区、字符数）由 `statusbar.vala` 绑定 buffer 光标/选区/编码/换行信号实现（代码核对）；其具体像素/文案为人工项。
- **关于**：`about` 动作可弹出；但版本显示为 `0.1.0-dev` 而非 `0.1.0`（见 D4，低）。

### T12 性能/内存 — ✅ PASS（内存绝对基线存疑，见下）
| 指标 | 目标 | 实测 | 判定 |
|---|---|---|---|
| 冷启动到可交互 | ≤ 1.0 s | 中位 **95 ms**（7 次：87–96 ms，计到 D-Bus actions 就绪） | ✅ |
| 10 MiB 加载 | ≤ 1 s | 8 MiB 54.7 ms、16 MiB 110 ms（10 MiB 约 ~70 ms 线性推算） | ✅ |
| 64 KiB 编码检测 | < 5 ms | **0.205 ms** | ✅ |
| 8 KiB 二进制判定 | < 1 ms | **0.0564 ms** | ✅ |
| 空壳稳态 RSS | 基线约 78 MB（文档） | **~144 MiB**（147,656 KiB） | ⚠️ 高于文档基线 |
| 8 MiB 文件加载后 RSS | ≤ 2×文件+视图开销 | **~190 MiB**（194,044 KiB），相对空壳增量 ~45 MiB（≈ 8 MiB 文本 + ~0.3 KB/行×104,858 行视图开销） | ✅（相对判据成立） |
- NFR-1/3/4/5 明确达标；NFR-2 的**相对**上限（≤2×文件+视图）成立，但**空壳绝对 RSS（~144 MiB）显著高于调研文档的 78 MB 基线**，疑似 GtkSourceView 全量语言规格/GL 渲染/字体缓存所致，建议后续单独剖析（记为观察项，非本矩阵硬失败）。NFR-6 交互流畅：冒烟中窗口响应正常、无卡顿；未做逐帧量化。

### T13 Wine/Windows 路线说明 — ✅ PASS（说明性，不适用实际构建）
- 执行 `tests/integration/run-wine.sh`：正确打印「本期仅 Linux/Wayland；Windows 仅路线文档；不做 mingw 交叉编译、不产出 PE」；检测到 `wine-11.23`，但无 `build-win/src/texte.exe` PE，故按预期跳过。文档明确「Wine 只测 PE、渲染/IME/DPI 须 Windows 真机；Wine 通过 ≠ Windows 兼容」。**本期不适用实际构建，说明文档正确**。

---

## 3. 端到端 GUI 保存验证（补充证据）
- 打开含中文的 UTF-8/LF 文件 → 触发 `win.newline-set::crlf`（标题出现 `*`）→ `win.save` → 磁盘字节变为 **CRLF** 且中文 UTF-8 完好；保存后 `*` 消失。证明 `FileSaver` 换行转换端到端生效。
- 打开 GBK 文件副本 → `win.save` → 磁盘仍为 **GBK**（`utf-8` 解码失败、`gbk` 解码含「中文」，非 UTF-8）。证明「绝不静默转码」端到端生效。
- 修改后 `win.close-tab` → 出现未保存确认对话框（`App ID: texte` 窗口计数 0→1），未直接关闭。
- 说明：上述动作经 `app.*`→`win.*` 外部 D-Bus 转发时，string 参数动作（`newline-set`/`reopen-as`）在**全新窗口的首次外部调用**可能不生效、需先执行一次其它窗口动作（已复现，记 D5，低）；实际 UI（状态栏菜单 `win.newline-set::crlf`、快捷键）走 `win.*` 直连，不受此影响。故保存功能本身无问题。

---

## 4. 缺陷清单（含归属，交协调者路由）

| # | 严重度 | 现象 | 证据 | 复现步骤 | 疑似归属文件 |
|---|---|---|---|---|---|
| **D1** | **高** | **`.json/.py/.js/.sh` 等文本文件被当作二进制拒绝打开**，无法使用；违反 AC-9.1/FR-2。根因：`is_binary_mime()` 用 `g_content_type_is_a(type,"application/x-executable")` 判定，而本机 GIO 对 `application/json`、`text/javascript`、`text/x-python`、`text/x-shellscript` 均返回 **true**，误触发 MIME 否决。 | harness `probe`：a.json(application/json)→BINARY_REJECTED；d.js(text/javascript)→BINARY_REJECTED；g.py(text/x-python)→BINARY_REJECTED；i.sh(text/x-shellscript)→BINARY_REJECTED；而 .c/.md/.css/.xml/.yaml/.txt → SUCCESS。GUI 逐文件：json/py/sh 弹「疑似二进制」对话框且不打开，`App ID: texte` 对话框窗口出现。Python 复现：`Gio.content_type_is_a("application/json","application/x-executable")==True`。 | 启动应用打开任一 `.json`/`.py`/`.sh` 文件 → 弹「该文件疑似二进制文件…」拒绝。 | **WP-1** `src/document/binary-detector.vala`（`is_binary_mime`）。建议：先放行 `text/*` 与已知文本 `application/*`（json/javascript/xml/yaml/…），`application/x-executable` 仅按**精确 MIME 或前缀**判定，不用 `is_a` 继承（该继承在本机误报）。 |
| **D2** | 中 | **小于 8 MiB 的单行超长文件不弹「确认后打开」**（直接加载），违反 AC-6.3 前半；高亮降级仍生效。根因：`has_overlong_line()` 只用 `ENCODING_SAMPLE_BYTES=64 KiB` 采样，而阈值 `MAX_LINE_LENGTH=65536` 恰等于采样上限，判断为 `run > 65536`，采样内最长仅 65536 → **永不触发**。 | harness2：`line100k.txt`（100,001B 单行）probe → `SUCCESS`（应 `NEED_CONFIRM`）；longline 200,001B 同理 `SUCCESS`。 | 打开一个 <8 MiB、单行 >65536 字符的文件 → 无确认框直接打开。 | **WP-1** `src/document/file-loader.vala`（`has_overlong_line` / `probe_and_read`）。建议：读取 `max_line_length+1` 字节（或整个文件若较小）再判断，改用 `>=`。 |
| **D3** | 低 | EUC-KR 样例状态栏编码显示 `UHC`（微软别名）而非 `EUC-KR`；解码正确无乱码。 | harness：euc-kr.txt → `enc=UHC`，文本含「한국어」、字节往返一致。 | 打开 EUC-KR 文件观察状态栏。 | **WP-1** `src/document/encoding-detector.vala` + `src/document/encoding-table.vala`（建议把 uchardet 的 `UHC` 归一为 `EUC-KR`，并补 `display_name` 映射）。 |
| **D4** | 低 | 「关于」版本显示 `0.1.0-dev` 而非项目版本 `0.1.0`（AC-16.1）。构建系统未注入 `TEXT_E_VERSION` 宏。 | `strings build/src/texte \| grep 0.1.0` → `0.1.0-dev`；全仓 `meson.build`/`src/meson.build` 无 `TEXT_E_VERSION` 定义。 | 打开「关于」查看版本。 | **WP-4** `meson.build`/`src/meson.build`（建议 `add_project_arguments('-DTEXT_E_VERSION="'+meson.project_version()+'"', language:'c')` 并让 Vala 可见）/ 与 **WP-3** `application.vala` 约定对齐。 |
| **D5** | 低 | 经**外部 D-Bus** `org.gtk.Actions.Activate` 调用 `app.*` 中的**字符串参数动作**（`newline-set`/`reopen-as`）在**全新窗口首次调用不生效**，需先执行任一其它窗口动作后才生效。`Describe` 显示 enabled=true（非禁用）。影响外部控制与自动化可测性；**UI 状态栏菜单/快捷键走 `win.*` 直连不受影响**。 | 复现：启动→`open-uri` 打开文件→连续两次 `newline-set::crlf` 均无效果（标题无 `*`、保存仍 LF）；执行一次 `toggle-wrap` 后再 `newline-set::crlf` → 生效（`*`、保存 CRLF）。 | 外部 D-Bus 连续调用 `app.newline-set` 观察无变化。 | **WP-3** `src/application.vala`（`forward_to_window`/`build_forwarded_actions`）/ `src/window.vala`（`update_action_states` 与 `building` 守卫、`dispatch_local_action`）。 |

> 数据安全评估：D1/D2 均为「拒绝打开 / 少一次确认」，**不会损坏或截断文件**；未发现任何写坏原文件的情况（原子写验证通过）。D1 影响面最大（常见文本类型无法编辑）。

---

## 5. 环境与已知限制（如实记录）
- **合成键盘注入不可用**：`wtype` 在 niri 下 rc=0 但不送达 GTK（无事件），故 T6/T10 的按键交互改用 GtkSource 引擎级 + GUI 动作级验证；IME（T10 AC-7.2）未能实测。
- **`Gtk-WARNING: No IM module matching GTK_IM_MODULE=`**：环境 `GTK_IM_MODULE` 为空导致的无害告警，与 IME 真机验证相关，非崩溃。
- **portal / CSD / 菜单 / 状态栏像素**：属人工交互项，脚本仅验证窗口存在、无 CRITICAL、动作可达。

---

## 6. 补充：官方 `tests/integration/run-linux.sh` 完整运行
（结果见下方“最终汇总”，运行时日志 `/tmp/opencode/texte-m4/runlinux-full.log`）

**实测结果：`PASS=24  FAIL=0  SKIP=3`（退出码 0）**，与 WP-4 交付基座一致。
- 环境 11 项 PASS；构建（`--skip-build` 复用）通过；`meson test` 5/5；Wayland 冒烟建窗且 niri 列表出现 TextE。
- 编码 12 个样例、二进制 6 个样例、大文件（8/64/65 MiB、longline、manylines）冒烟全部 PASS（进程存活不崩溃）。
- 3 项 SKIP 均为脚本声明的「需人工计时/单元测试测量」项（冷启动、编码/二进制耗时——本报告已用专门 harness 实测，见 §2 T12）。
- 性能参考 RSS（脚本采样）：empty 峰值 147,552 KiB；open-8MiB 194,392 KiB；open-64MiB 153,344 KiB（64 MiB 停在确认框未真正加载，故接近空壳）。与本报告 §2 T12 独立测量一致。
- 注：脚本只验证「进程存活/不崩溃」，其「全部通过」不代表本报告新发现的功能缺陷（D1/D2）不存在——那些需要本报告的真实内容级 harness 才能暴露。
- 日志：`/tmp/opencode/texte-m4/runlinux-full.log`。

---

## 7. 交付与清理
- 本报告：`docs/TEST-REPORT.md`（唯一改动的项目文件）。
- 其余产物：`/tmp/opencode/texte-m4/`（各 harness 源码/二进制、日志、E2E 工作副本）；大文件 `/tmp/opencode/texte-large/`（gen-large.sh 生成，可保留作证据）。
- 测试结束已清理全部遗留 GUI 进程（`pkill -x texte`）与临时大文件；未修改任何源码/构建文件；未执行 git 写操作。

---

## 8. 复测记录（日期 2026-12-04，HEAD `afc784b`）

> 修复提交：`6a2ae51` fix(document) 修复 D1/D2/D3；`37b3d78` fix(ui) 修复 D5 并接入 `TextE.VERSION`；`afc784b` 入库首轮报告。复测前 `ninja -C build` 无工作、二进制已对应 HEAD；工作区干净。复测脚本/日志位于 `/tmp/opencode/texte-m4/retest/`。

### 8.1 缺陷逐项关闭证据

**D1（高）— 已关闭**
- **字节级 harness**（真实 WP-1 代码，34/34 PASS）：`.json/.py/.js/.sh/.c/.md/.css/.xml/.yaml/.txt` 共 10 种文本类型全部 `SUCCESS`（不再 `BINARY_REJECTED`）；ELF/PNG/ZIP/随机含 NUL/夹 NUL 文本 5 种仍 `BINARY_REJECTED`；UTF-16LE-BOM 文本仍 `SUCCESS`（无回归）。
- **真实应用 GUI**（逐文件独立实例，均 PASS）：`.json/.py/.js/.sh/.c/.md/.css/.xml/.yaml` 9 个文件均正常打开（标题 `<file> — TextE`，无二进制对话框）；ELF/PNG/ZIP 3 个仍弹出「疑似二进制」拒绝对话框且不打开。
- 根因修复确认：`is_binary_mime()` 已改为「先放行 `text/*` 与已知文本 `application/*`（json/js/xml/yaml/toml/php/perl/ruby/python/shellscript/desktop/x-wine-extension-ini 等），二进制按**精确 MIME** 判定」，弃用 `is_a` 继承。

**D2（中）— 已关闭**
- 字节级：`line100k.txt`（100,001B 单行）→ `NEED_CONFIRM`；`line200k.txt`（200,001B）→ `NEED_CONFIRM`；普通短行 `normal.txt` → `SUCCESS`；**恰好 65,536 字符** → `SUCCESS`（无越界误报）。
- 根因修复确认：采样长度改为 `max(ENCODING_SAMPLE_BYTES, max_line_length+1)`，`has_overlong_line` 对 `> max_line_length` 触发。

**D3（低）— 已关闭**
- 字节级：`euc-kr.txt` → `encoding=EUC-KR`、`display_name=EUC-KR`、内容含「한국어」。其余 11 个编码样例仍正确解码（GB18030/BIG5/SHIFT_JIS/ISO-8859-1/UTF-8/UTF-16LE/BE/UTF-32LE 等）。
- 根因修复确认：`normalize_charset()` 将 `UHC/CP949/EUC-KR` 归一为 `EUC-KR`，`display_name()` 补相应映射。

**D4（低）— 已关闭**
- `strings build/src/texte | grep -E '^0\.1\.0'` → 仅输出 `0.1.0`（不再有 `0.1.0-dev`）。
- 根因修复确认：`build/src/config.vala` 生成 `namespace TextE { public const string VERSION = "0.1.0"; }`，`application.vala` 的 `version_string` 读取 `TextE.VERSION`。

**D5（低）— 已关闭**
- 真实应用 GUI（两种入口，均 PASS）：① 启动空窗口 → `open-uri` 打开文件 → **首个**外部动作 `newline-set::crlf` 即生效（标题变为 `*d5a.txt`，保存后磁盘为 CRLF）；② CLI 带文件参数启动 → **首个** `newline-set::crlf` 即生效（`*d5b.txt`，磁盘 CRLF）。
- 根因修复确认：页相关动作推迟到首标签建立后挂载、`request_open_file` 先暂存，外部 D-Bus 首次调用即生效（UI 原走 `win.*` 直连不受影响）。

### 8.2 T9 重判 — ✅ PASS（由 FAIL 改判）
- 多语言样例（`.json/.py/.js/.sh/.c/.md/.css/.xml/.yaml`）经真实应用**全部可正常打开**（见 D1 GUI 证据）。
- 高亮正确性：`meson test` 的 `test-highlight` **16/16 全过**（extension/content-type/shebang/priority/apply-buffer、light-dark scheme、degrade bytes/long-line/many-lines/restore、enabled/buffer）。
- 结论：首轮因 D1 导致 `.json/.py/.js/.sh` 无法打开而判 FAIL 的根因已消除，**T9 改判 PASS**。

### 8.3 单元测试与官方集成脚本
- **`meson test`（HEAD afc784b）：5/5 套件全绿**（validate-desktop-file、test-encoding、test-binary、test-convert、test-highlight）；套内断言 highlight 16/16、binary 15/15、convert 15/15 全 `ok`。
- **`tests/integration/run-linux.sh`（含 `gen-large.sh` 真实生成大文件）：`PASS=24  FAIL=0  SKIP=3`（退出码 0）**。3 项 SKIP 均为脚本声明的「需人工计时/单元测量」项（本报告已用专门 harness 实测覆盖，见 §8.4）。参考 RSS：empty 峰值 153,668 KiB；open-8MiB 200,480 KiB；open-64MiB 159,788 KiB。

### 8.4 性能复核（修复未引入回归）

| 指标 | 目标 | 首轮（8f7010a） | 复测（afc784b） | 判定 |
|---|---|---|---|---|
| 冷启动到可交互 | ≤ 1.0 s | 中位 95 ms | **中位 91 ms**（n=7，87–92） | ✅ 无回归 |
| 8 MiB 加载（SOFT 边界） | ≤ 1 s | 54.7 ms | **51.9 ms**（3 次中位） | ✅ |
| 64 MiB 加载（HARD 边界） | ≤ 1 s | 610 ms | **623.1 ms**（3 次中位） | ✅ 无回归 |
| 64 KiB 编码检测 | < 5 ms | 0.205 ms | **≤ 0.014 ms** | ✅ |
| 8 KiB 二进制判定 | < 1 ms | 0.0564 ms | **≤ 0.001 ms** | ✅ |
| 空壳稳态 RSS | 文档基线约 78 MB | ~144 MiB | **~150 MiB（153,292 KiB）** | ⚠️ 仍高于文档基线 |
| 8 MiB 加载后 RSS | ≤ 2×文件+视图 | ~190 MiB | **~195 MiB（199,828 KiB）** | ✅ 相对判据成立 |

> 说明：`gen-large.sh` 生成的是 8/16/64/65 MiB 档位（无恰好 10 MiB），故 10 MiB 以 8 MiB 边界及 64 MiB 上限两点夹逼——两者均远低于 1 s。
> 空壳绝对 RSS（~150 MiB）仍显著高于调研文档的 78 MB 基线，与首轮一致，属 GtkSourceView 全量语言规格/渲染/字体缓存等框架固定开销；**该项维持「部分通过/观察项」，未美化**。

### 8.5 T1–T13 最终判定表（HEAD `afc784b`）

| 编号 | 测试项 | 首轮 | 最终判定 | 依据 |
|---|---|---|---|---|
| T1 | 构建 | PASS | ✅ **PASS** | ninja 无工作（先前 72/72）；meson test 5/5 |
| T2 | Wayland 运行/单实例 | PASS | ✅ **PASS** | 冒烟建窗、niri 列出 TextE、无 CRITICAL |
| T3 | 编码样例（12） | PASS | ✅ **PASS** | 12/12 解码正确、往返一致 |
| T4 | 二进制拦截 | PASS | ✅ **PASS** | ELF/PNG/ZIP/NUL 5 类仍拦截，UTF-16 不误杀 |
| T5 | 大文件策略 | PASS | ✅ **PASS** | 8/64/65 MiB 边界正确；D2 修复后长行/多行确认框齐全 |
| T6 | 查找替换 | PASS | ✅ **PASS** | GtkSource SearchContext 引擎级验证（键盘注入受限） |
| T7 | 保存/另存/原子写/未保存保护 | PASS | ✅ **PASS** | GUI 端到端 CRLF/GBK 保持、未保存确认 |
| T8 | 多标签 | PASS | ✅ **PASS** | 双标签独立、切换互不干扰、关闭回退空标签 |
| T9 | GtkSourceView5 高亮 | ❌ FAIL | ✅ **PASS** | D1 修复后多语言全部可打开；highlight 16/16 |
| T10 | 编辑基础（撤销/重做/未保存/IME） | ⚠️ 部分 | ⚠️ **部分通过** | 撤销/重做/未保存标记 PASS；**IME 中文预编辑受环境限制未实测**（`GTK_IM_MODULE` 空、无注入通道），非失败 |
| T11 | 状态栏/多标签/设置/关于 | PASS | ✅ **PASS** | GSettings 4/4；D4 修复后关于版本 `0.1.0` |
| T12 | 性能/内存 | ✅ PASS（基线存疑） | ⚠️ **部分通过** | 冷启动/加载/检测全达标；**空壳绝对 RSS 仍高于文档 78 MB 基线**（环境/框架开销，观察项） |
| T13 | Wine/Windows 路线说明 | PASS | ✅ **PASS** | 说明文档正确，本期不适用实际构建 |

**最终计数：11 PASS、0 FAIL、2 部分通过（T10 环境限制、T12 内存绝对基线）**。

### 8.6 最终结论
- 首轮 5 个缺陷（D1 高 / D2 中 / D3·D4·D5 低）**全部修复并逐项复测关闭**，无回归（D1 修复未误杀二进制，D2 修复无误报普通文件，编码/保存/多标签照常）。
- **T9 由 FAIL 改判 PASS**；T1–T13 最终为 **11 PASS / 0 FAIL / 2 部分通过**，两项「部分通过」均为环境/基线限制，如实维持、未美化。
- 单元测试 5/5 套件全绿；官方 `run-linux.sh` **PASS=24 FAIL=0 SKIP=3**；性能复核**无回归**（冷启动中位 91 ms、64 MiB 加载 623 ms）。
- **本轮复测未发现新缺陷**。

---

*（报告结束：首轮记录 §1–§7 保持不变；最终结论以 §8 为准）*
