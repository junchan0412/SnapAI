# SnapAI 2.5.0

2026 年 12 月 14 日 · Apple Silicon · macOS 14 或更高版本

## 从命令面板查找历史

- 按 ⌘K 输入关键词，用 ⌘↩ 在全部历史记录中继续搜索。按回车仍会执行当前命令。
- 在「历史与会话」按 ⌘F 聚焦搜索框。筛选栏显示匹配数量，书签菜单可以保存筛选或复制链接。链接包含搜索词和筛选条件，分享前请检查其中的敏感信息。
- 新图标用两个对话气泡表示提问和回复。原来的四套配色、浅色与深色偏好都会保留。
- 修复长回复中的宽表格和代码块加载后，视图可能停在最后一段上方的问题。手动向上阅读仍会暂停跟随。

## 自动化与兼容性

- `snapai://history?q=发布&favorite=true` 打开匹配的收藏记录。也可以使用 action、model、tag。省略筛选条件时，已打开的历史页保留当前筛选。
- 导出、创建上下文和清空历史互斥。清空链接带筛选条件时会报错。要清空全部历史，请单独打开 `snapai://history/clear` 并在应用中确认。
- 快捷提问会拒绝空白预填文本。外部预填与草稿或截图冲突时返回 `draft_conflict`，保留原稿。快捷指令「切换 SnapAI 模型」现在要求填写模型名。
- Swift 调用方可用 `try AutomationURLCommand.historySearchURL(matching: criteria)` 生成筛选链接。直接构造命令时，`switchModel` 的模型名改为非可选字符串，`setToggle` 接受枚举，例如 `.setToggle(.redaction, enabled: true)`。解析结果新增 `.searchHistory`，穷举匹配时请补上这个分支。

本版继续使用项目自签名证书，未经过 Apple 公证。已安装用户可从菜单栏选择「检查更新」。
