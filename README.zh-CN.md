<img src="assets/icon/moon-clean-icon-128.png" width="72" alt="Moon Clean">

# Moon Clean

**先看清 Mac 空间花在哪，再决定清理哪些文件。** 从一个目录、一款应用或一组开发工具开始，查看占用和具体路径，在原生应用里逐项确认。

[English](README.md) · macOS 14+ · v0.19.0 · [MIT](LICENSE)

## 构建与启动

需要 Swift 6、Xcode 16 或更新版本及匹配的 macOS SDK。在仓库根目录执行以下命令。

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift test
bash scripts/build-app.sh
open "dist/Moon Clean.app"
```

生成的应用仅使用本机临时签名。应用界面支持中英文，HTML 报告目前使用中文。

## 第一次使用

- **看文件夹**　在「报告」里选择一个熟悉的小目录，打开 HTML，用 Finder 核对最大的几项。扫描会保留原文件。
- **看应用**　将「应用程序」里的 App 拖到概览页，分别核对应用本体、缓存和日志。正在运行的应用和受保护的数据可能会跳过，部分操作需要管理员授权。
- **看开发工具**　检查 AI 工具和开发环境的空间占用。聊天记录、配置和生成内容也会占空间，受保护的项目不会作为普通缓存处理。

清理操作需要在原生应用中确认。移入废纸篓后，磁盘可用空间可能不会立刻增加。符合条件且仍在废纸篓中的项目可尝试从历史记录恢复。重要文件请另做备份，清空前先确认应用能正常工作。

## 可选的只读命令行工具

```sh
skills/moon-clean-skill/scripts/moon-clean version
skills/moon-clean-skill/scripts/moon-clean folder ./Sources --redact
```

第二条命令会在 `~/.moon-clean/reports` 生成 HTML 与 JSON。需要独立的 [Agent Skill](skills/moon-clean-skill/SKILL.md) 时运行 `bash scripts/package-skill.sh`，默认输出到 `dist/moon-clean-skill/`，目标目录应尚未创建。

## 隐私与限制

扫描在本地完成，主动执行 `version --remote` 会访问 GitHub。命令行报告默认包含路径。即使加了 `--redact`，分享前仍应检查两个文件里的应用名、容量与时间等信息。移入废纸篓的记录和可选的使用统计保存在 `~/Library/Application Support/MoonClean/`，请勿将原始记录贴到 Issue 或发给外部智能体。

共享数据块、快照和硬链接会影响统计。温度依赖机型和传感器，部分设备无法读取。技术参考见[传感器说明](README.md#privacy-and-limits)。

项目代码及随附的报告工具采用 [MIT](LICENSE)，外部参考项目保留各自许可。
