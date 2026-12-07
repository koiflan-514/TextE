# TextE 编码与工程规范（CONVENTIONS）

> 文档版本：1.1
> 日期：2026-12-07
> 适用范围：TextE 全部源码、资源、测试与提交
> 配套文档：`docs/SPEC.md`、`docs/PLAN.md`
>
> **修订记录**：
> - 1.1（2026-12-07）：仓库已初始化，更新 §3 目录与 §4 Git 约定；补充 Markdown 文档 SPDX 头示例。
> - 1.0（2026-12-03）：初版。

本规范对所有并行开发包具有强制约束力；评审与合并前须逐条对照。

---

## 1. 许可证

### 1.1 项目许可证

- TextE 以 **GPL-3.0-or-later** 发布（既满足用户“GPL v3 开源”的承诺，又保留并入 GPLv2-or-later 代码/思路的兼容空间；见 `oss-editors.md` §7）。
- 仓库根目录必须有 **`COPYING`** 文件，内容为 **GNU General Public License v3.0 完整文本**（不得只放链接）。
- 建议同时提供 **`COPYING` 之外的**简短 `LICENSE` 说明或 README 中的许可段落，明确 “GPL-3.0-or-later”。

> ⚠️ 不得把项目声明为 `GPL-3.0-only`：一旦声明 v3-only，GPLv2-or-later 的代码（gedit/Mousepad 片段）将不可并入，且不可事后随意切换方向。

### 1.2 每个源文件的 SPDX 头（强制）

每个**新建**源文件/资源文件必须带 SPDX 标识。模板如下（按语言选择注释语法），`Copyright` 年份用创建年，作者写 `TextE contributors`。

**Vala / C（`/* */`）**
```vala
/* <文件名>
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
```

**CSS（`/* */`）**
```css
/* style.css
 * Copyright (C) 2026 TextE contributors
 * SPDX-License-Identifier: GPL-3.0-or-later
 */
```

**Meson / .desktop.in / shell（`#` 注释）**
```meson
# <文件名>
# Copyright (C) 2026 TextE contributors
# SPDX-License-Identifier: GPL-3.0-or-later
```

**XML / .gschema.xml / .metainfo.xml / .gresource.xml（`<!-- -->`）**
```xml
<!-- <文件名>
     Copyright (C) 2026 TextE contributors
     SPDX-License-Identifier: GPL-3.0-or-later
-->
```

**Markdown / HTML（`<!-- -->`）**
```markdown
<!-- <文件名>
     Copyright (C) 2026 TextE contributors
     SPDX-License-Identifier: GPL-3.0-or-later
-->
```

- 推荐采用 [REUSE](https://reuse.software/) 约定；如引入 `reuse` 工具，`reuse lint` 必须通过。
- `data/org.texte.TextE.metainfo.xml` 的 `<project_license>` 填 `GPL-3.0-or-later`。

### 1.3 第三方代码/资源的许可证规则（源自调研报告 §7）

> 原则：**只借鉴“思路/算法”，不复制 GPLv2-only 代码**；引入任何外部代码/资源前必须在此表登记并保留其原始许可头。

| 来源 | 许可证 | 能否链接/依赖 | 能否把代码并入 TextE | 复用资源 | 结论 |
|---|---|---|---|---|---|
| GTK4 | LGPL-2.1-or-later | ✅ | ✅（保持可替换库） | 主题/图标部分 CC-BY-SA | 可依赖 |
| GLib/GIO | LGPL-2.1-or-later | ✅ | ✅ | — | 可依赖 |
| libuchardet | MPL-1.1 / GPL-2.0-or-later / LGPL-2.1-or-later（三选一） | ✅ **动态链接** | ⚠️ 仅在明确选 GPL-2.0-or-later 分支且保留声明时可；优先不内嵌 | — | **动态链接，按 GPL-2.0-or-later 使用；README 注明** |
| GtkSourceView 5 | LGPL-2.1-or-later | ✅ 动态链接 | ✅（LGPL §3 保持可替换） | `.lang`/`styles` 为 LGPL/BSD 混合；**不打包进 gresource**，运行时用系统安装的语言包与内置 scheme | **主高亮控件，可依赖；不内置其语言包** |
| libadwaita | LGPL-2.1-or-later | （本方案未采用） | — | — | 未采用 |
| GNOME Text Editor | GPL-3.0-or-later | ❌ 不同程序 | ✅ 可并入（保留版权/GPLv3 声明、标注修改） | appdata CC0 可用 | **最值得读的样板**；抄写保留文件头 |
| gedit | GPL-2.0-or-later | ❌ | ⚠️ 仅当 TextE 为 or-later 且逐文件核对；**本项目只借鉴思路** | — | 不直接抄代码 |
| Mousepad | GPL-2.0-or-later | ❌ | ⚠️ 同上；**只借鉴思路** | — | 不直接抄代码 |
| **Leafpad** | **GPL-2.0（按 v2-only 谨慎对待）** | ❌ | ❌ **绝不并入** | ❌ | **仅参考交互，代码/资源一律不用** |
| l3afpad | GPL-2.0-or-later | ❌ | ⚠️ 只参考 | — | 只参考 |
| elementary Code | GPL-3.0 | ❌ | ⚠️ 技术上可，但 GTK3+Granite 无价值 | — | 只参考其迁移经验 |
| Notepadqq | GPL-3.0 | ❌ | ⚠️ C++/Qt 无迁移价值 | — | 只学 uchardet 用法 |
| libmagic(file) | BSD-2-Clause | ✅ | ✅ | — | 许可可，但**不引入**（体积/跨平台成本） |
| GNU iconv(libiconv) | LGPL-2.1-or-later | ✅ | ✅ | — | Windows 构建可用 |
| PCRE2 | BSD-3-Clause | ✅（间接） | — | — | GtkSourceView 依赖；本方案不用 |

**落地细则**
1. 任何“建议采用”的算法（BOM 字节表、txtvsbin 白/灰/黑名单、30% 规则、编码候选顺序）属于**思想/事实**，可独立实现；但**不得逐行复制**他人代码、变量名、注释结构。
2. 提交信息中注明灵感来源，例如：`inspired by zlib txtvsbin (see docs/research/oss-editors.md §6.1)`。
3. `vapi/uchardet.vapi` 为本项目**自写的接口声明**（仅函数签名，加 SPDX `GPL-3.0-or-later` 头）。若改为沿用上游 `vala-extra-vapis` 的 uchardet.vapi，须核对上游 LICENSE 并保留其声明。
4. `COPYING` 之外，`README.md` 中增加“第三方组件与许可”小节，列明 libuchardet 以 GPL-2.0-or-later 使用。

---

## 2. Vala 编码风格

以 GLib/Vala 社区惯例为准（与 GObject 生态一致）。

### 2.1 命名

| 类别 | 规则 | 示例 |
|---|---|---|
| 命名空间 | PascalCase | `TextE` |
| 类 / 结构 / 枚举类型 | PascalCase | `FileLoader`、`LoadResult`、`TokenKind` |
| 方法 / 函数 | `snake_case` | `probe_and_read ()`、`looks_binary ()` |
| 属性 / 字段 / 局部变量 | `snake_case` | `newline_type`、`has_bom` |
| 常量 | `UPPER_SNAKE_CASE` | `SOFT_MAX_BYTES`、`HARD_MAX_BYTES` |
| 枚举值 | `UPPER_SNAKE_CASE` | `LoadOutcome.BINARY_REJECTED` |
| 信号 | `snake_case`（过去式/事件名） | `encoding_changed`、`title_changed` |
| 回调 / 闭包 | `snake_case` | `on_cursor_moved` |

- 类名/方法名沿用第 3 节接口契约冻结的拼写，**不得擅自改名**（否则破坏跨包对接）。

### 2.2 格式

- **缩进 4 空格，禁止 Tab**；续行缩进 4 的倍数。
- 行宽建议 ≤ 100 字符（硬上限 120）。
- 大括号采用 **K&R（1TBS）**：左括号与语句同行，`else`/`catch` 紧接 `}`。
- 每个 `.vala` 文件顶层声明顺序：`namespace` → 类型定义（`enum`/`struct`）→ `class`。
- 类内成员顺序：常量 → 属性/字段 → 构造 → 公开方法 → 私有方法 → 信号。
- 单行 `if` 也建议加花括号（避免悬垂）。
- 使用 `var` 做局部推断（类型明显时）；公开 API 与字段显式写类型。

### 2.3 注释语言

- **注释与文档注释可用简体中文**；公开 API 用 Vala 文档注释 `/** ... */`，至少写一句功能说明与参数/返回值。
- 关键算法/坑点（如“GB18030 不能作首候选”“iconv 可能输出 NUL”）必须写中文注释说明原因。
- 不许保留大段被注释掉的死代码；调试代码提交前删除。

### 2.4 错误处理

- 可失败操作使用 `throws GLib.Error` 或返回显式结果类型（如 `LoadResult.outcome`）；**不吞异常**。
- 面向用户的错误必须是**中文、具体、可操作**的提示（禁止把英文内部错误串直接抛给用户）；不得使用误导性文案。
- 异步操作统一 `async` + `Cancellable?`；**不在主线程 `join`/忙等**；编码检测与文件读取不得阻塞主循环。
- 不使用 `assert`/`abort` 做用户输入校验；`return_if_fail`/`warn_if_fail` 仅用于内部不变量。
- 解析/IO 的边界（空文件、超短文本、超长行、只读文件、外部修改）必须有明确分支且不崩溃。

### 2.5 内存与引用管理

- 依赖 Vala 的引用计数；注意 `owned` / `unowned` 语义：
  - 返回新建对象用 `owned` 或不标注；保存外部引用用 `unowned` 以避免额外引用环。
- **避免循环引用**：信号连接若会形成对象间互持，使用 `connect_object` 并在销毁时 `disconnect`，或使用弱引用。
- 大缓冲（`uint8[]` 原始字节、解码中间串）用后立即置 `null`/离开作用域释放，保证加载峰值 ≤ 2× 文件大小（NFR-2）。
- 不在热循环（高亮逐行、编码逐字节）内创建临时 `string`/闭包；复用 `GLib.Regex` 编译结果并缓存。
- `GLib.File`/`GFile` 取代 `char*` 路径（Windows UTF-16 安全）；换行、路径一律经 GLib API。

### 2.6 其他

- 统一 `--target-glib=2.76`（见 PLAN §5.2）；只使用 ≤ GTK 4.22 的 API（vapi 覆盖范围）。
- 枚举/结果类型尽量穷尽 `switch`，保持可读性。
- 面向对象边界：`Document` 是文件状态唯一真相（持有 `GtkSource.Buffer`）；`HighlightController` 只对缓冲区设 language/scheme/highlight_syntax，不修改文档内容；`Page` 负责编排。
- **GSV5 边界（强制）**：GtkSourceView5 只作显示与高亮；**禁止**在 `Document`/`FileLoader`/`FileSaver` 中使用 `GtkSource.FileLoader`/`FileSaver`/`Encoding`（加载、编码识别、二进制判定、保存全部走自建层，见 `PLAN.md` §2）。

---

## 3. 目录结构

```
TextE/
├── meson.build / meson_options.txt        [WP-4]
├── COPYING / README.md / PRIVACY.md / .gitignore  [WP-4]
├── docs/
│   ├── SPEC.md / PLAN.md / CONVENTIONS.md
│   ├── TEST-REPORT.md
│   └── research/oss-editors.md / toolchain-env.md
├── src/
│   ├── meson.build                        [WP-4]
│   ├── main.vala application.vala window.vala page.vala platform.vala  [WP-3]
│   ├── ui/                                [WP-3]  statusbar/find-bar/encoding-dialog/settings-dialog/confirm-dialogs/menu
│   ├── document/                          [WP-1]  document/file-loader/file-saver/binary-detector/encoding-detector/encoding-table/file-limits
│   └── source/                            [WP-2]  language-support/source-view-factory/highlight-controller
├── data/                                  [WP-3]  style.css / *.gresource.xml / *.gschema.xml / *.desktop.in / *.metainfo.xml / icons/
│   └── meson.build                        [WP-4]
├── vapi/uchardet.vapi                     [WP-1]
├── po/                                    [WP-4]  POTFILES.in / LINGUAS / en.po
└── tests/
    ├── meson.build                        [WP-4]
    ├── test-*.vala                        [WP-1 / WP-2]
    ├── data/{encoding,binary}/            [WP-1]
    └── integration/                       [WP-4]
```

- 构建产物只在 `build/` 下（`.gitignore` 忽略）。
- 除 `docs/` 外，任何目录下的文件归属以 `PLAN.md` §4 为准；新增文件须先登记再由 WP-4 更新构建文件。
- 若发行版未随包提供 `gtksourceview-5.vapi`，兜底文件 `vapi/gtksourceview-5.vapi` 由 **WP-4** 提供（`vapi/uchardet.vapi` 仍归 WP-1）。

---

## 4. Git 使用约定

### 4.1 仓库与归属

- 仓库已初始化，默认分支为 `main`；远程 `origin` 指向
  `git@github.com:koiflan-514/TextE.git`（SSH）。
- **不重写已推送历史、不强推**。需要修正时新增提交；确需改写未推送的本地历史时，须在提交说明中注明原因。
- WP-4 是 Git 仓库与构建文件的**唯一维护者**；其他工作包在自己的分支提交，由 WP-4 负责合并与构建文件冲突解决。
- 新环境首次使用前确认远程与认证：`git remote -v`、`ssh -T git@github.com`。SSH 认证失败时应停止并如实报告，**不得绕过认证**（不切换到匿名 HTTPS、不关闭主机校验）。

### 4.2 `.gitignore`（WP-4 维护，至少包含）

```
/build/
/builddir/
*.o
*.d
*.c~          # valac 生成物（若外露）
.cache/
.opencode/    # 协作 harness 状态，不入库
*.swp
*~
```

### 4.3 分支与提交节奏

- 建议每个工作包一个长期分支：`wp1-doc`、`wp2-source`、`wp3-ui`、`wp4-build`。
- **提交信息用 Conventional Commits**：`<type>(<scope>): <简述>`，简述中英文皆可，优先中文：
  - `type` ∈ `feat / fix / docs / refactor / test / build / chore / perf`
  - `scope` 用模块名，如 `doc`、`highlight`、`ui`、`build`
  - 例：`feat(doc): 实现 BOM→UTF-8→uchardet 编码检测流水线`
- **小步提交**：一个逻辑变更一次提交；不把生成物/无关格式化混入。
- **提交前自检**：本包代码能通过 `ninja -C build`；涉及测试的能通过 `meson test -C build`。
- **里程碑打标签**：M1 → `v0.1.0-m1`、M2 → `v0.1.0-m2`、M3 → `v0.1.0-m3`、M4 → `v0.1.0`（当前仓库尚未打标签，发布流程中补打）。
- **禁止**：提交 `build/` 产物、提交含密钥/本机绝对路径的配置、提交未带 SPDX 头的新源文件。

---

## 5. UI 文案语言策略

**决策：中文为主 + gettext 预留英文。**

- **源码中的用户可见字符串一律使用简体中文**，并用 gettext 包裹 `_("…")`（Vala 中 `_()` 由 `GLib`/`gettext` 提供，配合 `i18n.gettext` 抽取）。
- 默认运行即显示中文（源码串即中文，无需翻译目录即可正确显示）。
- gettext 基础设施（`po/`、`POTFILES.in`、`LINGUAS`）就绪；**预留 `po/en.po`（英文）**，英文翻译作为后续补全项，不阻塞当前版本。
- 术语统一（术语表 `po/glossary` 可后续建立）：
  - 编码 / 换行符 / BOM / 另存为 / 查找 / 替换 / 行号 / 自动换行 / 高亮 / 缩进 / 二进制文件 / 只读
- 错误与提示：中文、具体、给下一步；不得出现英文内部错误串（见 §2.4）。
- 菜单/按钮/对话框标题全部走 `_()`，禁止拼接字符串产生不可翻译文本（用格式化占位 `_("文件 %s 过大").printf (name)`）。

---

## 6. 测试规范

### 6.1 单元测试框架

- 使用 **GLib.Test 框架**（`GLib.Test.add_func(...)` + `assert_*` 系列），以 Vala 编写；由 Meson `test()` 注册。
- 每个测试可执行文件一个主题，命名 `test-<area>.vala`；测试函数命名 `test_<case>`。
- 纯逻辑模块（编码/二进制/转换/高亮规则）必须有单元测试，且能在**无显示环境**下运行（不依赖 GTK 窗口）。
- 运行：`meson test -C build --print-errorlogs`。

### 6.2 覆盖要求

- **EncodingDetector**：BOM 各类型、严格 UTF-8、各 CJK 样例识别、短文本回退、候选顺序、`decode`/`encode` **往返一致性**（round-trip）。
- **BinaryDetector**：ELF/PNG/ZIP/随机二进制/文本夹 NUL 判二进制；UTF-16/32 文本不误判。
- **FileLimits**：`need_confirm`/`too_large` 边界（等于阈值、跨阈值）。
- **LanguageSupport**（WP-2）：`guess()` 按扩展名/content-type/shebang 返回的 `GtkSource.Language` id 正确；无法识别返回 null；`scheme_for()` 亮/暗选择正确。
- **HighlightController**（WP-2）：`update_for_size()` 超阈值时 `buffer.highlight_syntax == false` 且发出 `highlight_disabled_for_performance`；`enabled` 映射正确（不测像素）。
- 转换/解码的边界：空文件、单字节、含非法序列（记录失败字节）、iconv 输出 NUL 的情形。

### 6.3 样例文件组织

- `tests/data/encoding/`：各编码样例（GBK、GB18030、Big5、Shift-JIS、EUC-KR、Latin-1、UTF-8、UTF-8-BOM、UTF-16LE-BOM、UTF-16BE-BOM、UTF-32LE-BOM、纯 ASCII）。每样例配一个 `.expected`（期望的 UTF-8 文本）或在测试里内联期望。
- `tests/data/binary/`：ELF 头片段、PNG 头、ZIP 头、随机二进制、`text-with-nul.bin`（文本夹 NUL）。
- **大文件不入库**：用 `tests/integration/gen-large.sh`（或 meson `custom_target`）按需生成（如 `truncate` + `yes` 造 8/64 MiB、构造超长单行），避免仓库膨胀。
- 样例文件本身也是小体量二进制/文本，**同样加 SPDX 头**（二进制样例在 README 注明来源与许可；自造样例注明 “generated for TextE tests”）。

### 6.4 集成测试

- `tests/integration/run-linux.sh`：`meson setup build` → `ninja -C build` → `meson test -C build` → 在 Wayland 会话下以 `timeout` 启动应用做冒烟（检查进程存活、无崩溃），并对编码样例/二进制样例做打开-保存脚本化验证（能自动化的部分）。
- `tests/integration/run-wine.sh`：**说明性脚本**——需先有 MSYS2 UCRT64 产出的 PE；本机无 mingw GTK4，故脚本只做“检测到 `texte.exe` 才运行 Wine 冒烟，否则打印说明并跳过”，不得声称 Wine 通过等于 Windows 兼容。
- 集成测试结论与不适用项（如真机渲染/IME）在 `tests/integration/README.md` 中如实记录。

### 6.5 合并门槛

- 合并到 `main` 前：`ninja -C build` 零错误 + `meson test -C build` 全绿 + 新增源文件带 SPDX 头 + 通过 lint（如启用 `reuse lint`）。
- 每个里程碑结束按 `PLAN.md` §6 的退出标准逐项勾选。

---

*（CONVENTIONS 结束）*
