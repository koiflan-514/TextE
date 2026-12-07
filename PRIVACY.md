<!-- PRIVACY.md
     Copyright (C) 2026 TextE contributors
     SPDX-License-Identifier: GPL-3.0-or-later
-->

# TextE 隐私声明

> 文档版本：1.0
> 日期：2026-12-07
> 适用范围：TextE 0.1.0（`meson.build` 中的 `project.version`）
> 说明：本声明描述当前版本代码的实际行为，随代码变化更新；不构成对第三方组件独立行为的法律承诺。

## 结论

TextE 是一个本地纯文本编辑器。当前版本：

- **不收集**个人信息、使用统计或诊断数据；
- **不包含**遥测、分析、广告、账号系统、云同步、自动更新或崩溃上报；
- **不主动发起**网络连接；
- **不上传**用户打开或编辑的文件内容；
- 文件读写与设置存储均在**本机**完成。

## TextE 处理哪些数据

### 1. 用户打开/保存的文件

- 仅在用户通过“打开/另存为”、命令行参数、拖放或系统文件选择器指定文件时，读取或写入该文件。
- 打开时先读取有限采样（二进制判定 8 KiB、编码检测 64 KiB）；大文件需用户确认后才读取全文。
  完整流程见 `docs/SPEC.md` FR-2、FR-3、FR-5、FR-6。
- 保存时使用 GLib `GFile.replace_contents` 原子替换目标文件：对本地文件，GLib 在目标位置
  创建临时文件并在成功后替换；失败时不会静默写坏原文件。除原子写期间的临时文件外，
  TextE 不会在项目目录、缓存目录或云端另存副本。
- TextE 不建立文件索引，不扫描用户主目录；除用户显式指定的启动文件外，不在启动时读取其他
  文件内容。

### 2. 本地设置（GSettings）

当前版本使用 GSettings schema `org.texte.TextE` 保存界面与编辑偏好，例如字体/字号、
自动换行、行号、高亮开关、主题模式、默认编码/换行、大文件阈值、是否启用 uchardet。

- 存储位置由 GLib GSettings 后端决定；Linux 上通常是 dconf 数据库（如
  `~/.config/dconf/user`）或 keyfile 后端。TextE 不自行决定或上传该数据。
- 当前代码**不把文件内容、文件路径或最近文件列表写入 GSettings**。schema 中保留的
  `reopen-last-session` 键目前未被应用逻辑使用；当前版本不恢复上次会话。
- 可通过系统设置工具或 `gsettings` 查看/重置，例如：

  ```sh
  gsettings list-recursively org.texte.TextE
  gsettings reset-recursively org.texte.TextE
  ```

  需要 schema 已安装；开发构建可先设置 `GSETTINGS_SCHEMA_DIR=build/data`。

### 3. 进程间通信

TextE 使用 `Gtk.Application` 的单实例机制。同一用户会话内再次启动时，新进程通过**本机
D-Bus 会话总线**把要打开的文件参数转交给已有进程。该通信仅在本机用户会话内进行，不涉及
网络。

### 4. 剪贴板

复制/剪切/粘贴使用系统剪贴板，仅在用户执行相应操作时读写；TextE 不轮询剪贴板，也不将其
内容保存或上传。

## 可能触发的网络访问

TextE 应用代码中没有 HTTP/FTP/WebSocket 客户端、遥测 SDK、崩溃上报或自动更新逻辑。以下
情形可能间接产生网络访问，均由用户显式操作或系统组件完成，不属于 TextE 主动上传数据：

1. **打开“关于”中的网页链接**：关于对话框包含静态网页链接。只有用户点击时，GTK 才会调用
   系统默认浏览器打开；之后的网络访问由浏览器负责。
2. **打开远程 URI**：如果用户通过命令行、拖放或文件选择器显式打开由 GVfs 等系统组件提供的
   远程位置（如 `sftp://`、`smb://`），读取/写入由系统 GVfs 后端完成，可能产生网络流量。
   TextE 自身不实现网络协议、不建立套接字。
3. **系统级服务**：GTK/GIO、桌面 portal、字体/主题服务等第三方组件可能按系统配置访问本地
   服务；TextE 不向它们传递文件内容用于分析或上传。

除此之外，TextE 不会在启动、编辑、保存或退出时联网。

## 第三方组件

TextE 动态链接 GTK4、GLib/GIO、GtkSourceView 5，并可选链接 libuchardet。这些组件在 TextE
中用于本地 UI、文本显示/高亮和编码统计检测；TextE 不集成它们的遥测或在线服务。各组件的
许可证与使用方式见 `README.md` 和 `docs/CONVENTIONS.md`。

## 数据保留与删除

- 用户文件保留在用户选择的路径，直到用户自行删除或覆盖；卸载 TextE 不会删除用户文件。
- 设置保留在本地 GSettings 存储中，可用上面的 `gsettings reset-recursively` 清除，或按桌面
  环境方式清理 dconf/keyfile。
- TextE 不维护服务器端副本，因此不存在“向 TextE 申请删除云端数据”的流程。

## 适用范围与更新

本声明适用于本仓库当前 `main` 分支的 TextE 0.1.0。若后续版本引入网络功能、崩溃上报、
自动更新或会话恢复，应在发布前同步更新本文件与 `README.md`。

## 依据（代码核对）

本声明依据以下实现核对（2026-12-07）：

- `src/application.vala`：`Gtk.Application` 单实例、GSettings 初始化、URI 打开动作；无网络请求。
- `src/document/file-loader.vala`、`src/document/file-saver.vala`：本地 `GFile` 读取/原子写入；
  无上传。
- `src/document/encoding-detector.vala`、`src/document/binary-detector.vala`：本地采样与编码/
  二进制判定。
- `src/source/*`、`src/ui/*`：GtkSourceView 显示/高亮与本地 UI；无遥测。
- `data/org.texte.TextE.gschema.xml`：本地设置键；不含文件内容。
- `data/org.texte.TextE.metainfo.xml`、`src/window.vala`：仅静态项目/主页 URL，无自动访问。

如需报告隐私问题，请在本仓库提交 issue：<https://github.com/koiflan-514/TextE/issues>。
