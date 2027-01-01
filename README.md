# SnapAI

SnapAI 是一款原生 macOS 菜单栏 AI 助手。选中文字就能翻译、润色、总结或解释代码，也可以在工作台写问题、附加图片，或接着上次的对话继续。

[下载 SnapAI 4.4.0（Apple Silicon）](https://github.com/junchan0412/SnapAI/releases/download/v4.4.0/SnapAI-v4.4.0.zip) · [发布说明](docs/releases/RELEASE_NOTES_4.4.0.md) · [文档索引](docs/README.md)

![工作台的提问区、常用动作和最近记录](docs/screenshots/snapai-workspace-light.png)

## 当前版本 4.4.0

- 结果窗手动选择模型后默认只使用该模型；可单次允许备用，并遵守全局回退范围和隐私限制。
- 在 AI 服务商页点击「检查模型权限」，可批量检查已启用模型或整个目录。检查仅发送极小测试内容，可能产生服务商费用；模型验证与配置就绪独立。
- 回退支持同服务商、跨服务商或白名单，以及仅对超时、断网、408/429/5xx 回退。请求记录明确显示实际服务商与回退原因，匿名导出仍不含端点或正文。
- 结果窗提供恢复默认尺寸、错误详情与最小失败摘要。更多说明见 [4.4.0 发布说明](docs/releases/RELEASE_NOTES_4.4.0.md)。

- 菜单栏启动时按需加载窗口与请求组件。浮窗隐藏后短时间内可直接复用，持续隐藏时释放不再使用的视图，保留草稿与回答。
- 导入大图和截图时先降低解码尺寸，保留原有的上传尺寸和字节限制。本机 OCR 使用独立进程，识别完成后释放模型缓存。详见[内存实测](docs/baselines/RUNTIME_MEMORY_BASELINE.md)。
- 修改动作名称或快捷键后，主菜单和状态栏菜单同步刷新。

## 翻译引擎

在「动作与快捷键」展开「翻译」，选择默认引擎和语种。选中文字后按 Option + T。自动模式将中文译为英语，其他语言译为简体中文。结果窗口的引擎菜单可临时换用其他服务。旧动作沿用 AI 翻译。

| 引擎 | 使用条件 |
| --- | --- |
| [Apple 翻译](https://developer.apple.com/documentation/translation/translationsession) | macOS 15 及以上。在本机处理，按系统提示下载所需语言包 |
| [微软翻译](https://learn.microsoft.com/en-us/rest/api/translator/translator/translate) | Azure Translator 密钥。区域资源还需填写资源区域，使用全球公共端点 |
| [谷歌翻译](https://docs.cloud.google.com/translate/docs/reference/rest/v2/translate) | 启用 Cloud Translation Basic v2 的 Google Cloud API 密钥 |
| AI 翻译 | 使用已配置的模型，支持自定义提示词、图片和追问 |

前三种引擎无需配置 AI 模型。图片请先用 OCR 识别并仅发送文字。云端引擎仅接收按隐私设置处理的待译正文，可能产生服务商费用。「仅本机」会阻止微软和谷歌翻译。密钥在本机加密保存，同一引擎的动作共用，清空后保存即可移除。配置导出和同步只保留引擎选择。翻译失败时不会自动转给其他引擎。

也可在「扩展与同步 → 动作扩展 → 翻译扩展」检查并安装三个独立命令。可按需授权自动化与历史记录。扩展命令固定使用授权引擎，展开命令即可配置对应云端密钥。任务流中的专用翻译步骤沿用该引擎，跳过模型选择。

## 扩展、同步与任务流

- 在「扩展与同步」查看、安装和升级 JSON 动作模板。模型调用、自动化与历史保存分别授权。打开内置示例可复制模板并检查提示词。
- 通过云盘目录同步动作与任务流、上下文或路由偏好。首次配对需要单独传递密钥，冲突按配置组确认。详见[配对与恢复说明](docs/releases/RELEASE_NOTES_4.0.0.md)。
- 任务流可为每一步选择首选模型、传递前确认、取消并重试。展开已完成步骤可查看输入、原始输出和耗时。

![动作扩展与可选授权](docs/screenshots/snapai-extensions-light.png)

![加密同步范围与密钥配对](docs/screenshots/snapai-sync-light.png)

![逐步选择模型与确认节点](docs/screenshots/snapai-workflow-light.png)

## 追问与请求记录

- 结果窗口可为单个会话绑定项目背景，也可选择跟随全局或停用项目。已启用的项目背景和任务记忆会随追问和重试发送。
- 手动添加任务记忆，或从对话摘取并追溯原消息。支持启用、删除和发送前预览。记忆遵守会话保留与隐私策略。
- 请求记录展示成功、失败、取消、手动重试、首字和总耗时以及实际路由。记录最多保留 200 条且只保存在内存。可导出带匿名模型编号的 JSON。

![activity](docs/screenshots/snapai-activity-light.png)

- **在工作台开始。** 从菜单栏或应用内按 ⌘1 打开工作台。选择动作和模型，直接输入、从文件添加图片、粘贴或截图。常用动作按使用频次排列。
- **从历史继续。** 点击最近记录或收藏查看详情。将完整原文带回工作台编辑时，SnapAI 会保护已有草稿，等你确认发送。要带上多轮上下文，请选择“恢复会话”。
- **专注阅读。** 在结果窗口按 ⇧⌘F，隐藏原文与追问区，放大正文、收窄行宽。再次按下即可返回。
- **先看模型会怎么选。** 在“模型与路由”切换动作，比较短文、长文和图片的首选与备用模型。预览只在本机计算，实际请求还会考虑对话内容和隐私设置。
- **更快找到设置。** 按 ⌘K 搜索取词、隐私、上下文或同步，直接进入对应分组。动作可按名称、分组和启用状态筛选。

![专注阅读模式](docs/screenshots/snapai-reading-dark.png)

## 模型与服务商

- **OpenAI Responses API 与自定义 User-Agent**。任意 OpenAI 兼容服务商可一键切换 `Chat Completions (/chat/completions)` 与 `Responses (/responses)` 模式（支持流式输出、推理摘要、图文多轮对话与用量统计）；支持为每个服务商自定义 `User-Agent`（内置常用预设），统一应用于对话、测活与拉取模型。
- **独立 AI 服务商工作台**。左侧服务商列表支持搜索、状态筛选、拖拽调整回退优先级、一键全检与快速开关；右侧提供 API Key 安全显隐/粘贴、实时最终请求 URL 预览（支持「保持原路径」或尾部 `#`）、延迟测活与分类错误诊断。
- **Google Gemini 原生协议与 16 家预设商店**。原生支持 Gemini 流式输出、思考链、视觉输入与用量统计；内置 OpenAI、Anthropic、Gemini、DeepSeek、OpenRouter、Groq、xAI、硅基流动、Kimi、智谱 GLM、阿里云百炼、火山引擎豆包、Ollama、LM Studio、Apple 本机模型等可搜索预设。
- **精选模型、目录弹窗与自定义请求头**。支持按系列分组与能力筛选模型目录、一键启用推荐模型、加密保存敏感自定义 HTTP 请求头、一键克隆服务商与本机回环免占位 Key，服务商上限 32。

协议和接入细节见 [2.6.1 发布说明](docs/releases/RELEASE_NOTES_2.6.1.md) 和 [2.6.0 发布说明](docs/releases/RELEASE_NOTES_2.6.0.md)。
开发资料从 [文档索引](docs/README.md) 进入；上一轮工程检查见 [项目报告](docs/reports/PROJECT_HEALTH_2026-10-25.md)，后续安排见 [路线图](docs/roadmap/ROADMAP_2026-10-25.md)。历次版本记录见 [归档索引](docs/archive/README.md)。

![SnapAI 模型与路由](docs/screenshots/snapai-model-light.png)

截图使用演示数据。

## 系统要求

- macOS 14 Sonoma 或更高版本；当前预编译发布包面向 Apple Silicon
- 一个可用的 AI 服务,例如 OpenAI、DeepSeek、Claude、Ollama 或 LM Studio
- 跨应用取词、复制兜底与写回需要辅助功能权限。仅使用工作台或快捷提问输入内容时可跳过授权。截图另需屏幕录制权限。

## 快速安装

1. 打开 [GitHub Releases](https://github.com/junchan0412/SnapAI/releases),下载最新的 `SnapAI-vX.X.X.zip`。
2. 解压后把 `SnapAI.app` 移动到 `/Applications` 或 `~/Applications`。
3. 如果 macOS 提示“已损坏”“无法打开”或“来自未认证开发者”,执行:

```bash
xattr -cr /Applications/SnapAI.app
open /Applications/SnapAI.app
```

如果放在用户应用目录:

```bash
xattr -cr ~/Applications/SnapAI.app
open ~/Applications/SnapAI.app
```

4. 从引导页进入“AI 服务商”，选择本机或云端服务，按需填写 API Key 并启用模型。到“模型与路由”确认默认模型。
5. 在工作台输入问题，按 Return 发送，按 Shift 或 Option 加 Return 换行。工作台与快捷提问各有独立草稿。关闭主窗口后工作台草稿仍在，退出应用后不保留。
6. 如需处理其他应用中的选区，在“系统设置 → 隐私与安全性 → 辅助功能”中允许 SnapAI。可到“权限与诊断”检查授权状态。

## 为什么需要 xattr -cr

SnapAI 当前没有 Apple Developer ID,也没有 Apple notarization。浏览器从 GitHub 下载后,macOS 会给应用添加 quarantine 隔离属性。未公证应用在隔离状态下可能被 Gatekeeper 拦截,表现为“应用已损坏”或“无法打开”。

`xattr -cr /Applications/SnapAI.app` 会递归清除应用 bundle 上的 quarantine 等扩展属性。它只解决 Gatekeeper 隔离问题,不会替代辅助功能权限或屏幕录制权限。

应用内更新由 Sparkle 处理。上述命令仅用于受信任安装包的首次手动安装或手动覆盖安装排障。

## 默认快捷键

| 动作 | 快捷键 | 说明 |
| --- | --- | --- |
| 打开工作台 | `Command + 1` | SnapAI 在前台时使用，命令面板打开时由面板处理 |
| 打开模型设置 | `Command + ,` | SnapAI 在前台时使用 |
| 切换专注阅读 | `Shift + Command + F` | 在结果窗口使用 |
| 提问 | `Option + A` | 对选中文字提问或解释 |
| 翻译 | `Option + T` | 按动作设置选择翻译引擎和目标语言 |
| 润色 | `Option + P` | 润色选中文字,默认进入替换确认 |
| 总结 | `Option + S` | 总结选中文字 |
| 解释代码 | `Option + E` | 解释选中的代码或配置 |
| 快捷提问面板 | `Option + Space` | 不依赖选区,直接输入文本或图片 |

所有动作、快捷键、Prompt、模型和供应商都可以在设置页修改。若录制混乱或发生冲突,进入:

```text
设置 -> 动作 -> 恢复默认快捷键
```

恢复默认会重置默认动作和快捷提问面板的快捷键;如果自定义动作占用了这些默认组合,SnapAI 会清除冲突的自定义动作快捷键,但不会删除自定义动作本身。

## 基本使用

1. 在网页或编辑器中选中文字；兼容性取决于目标应用的 AX 和复制行为。
2. 按默认快捷键,例如 `Option + A` 提问或 `Option + P` 润色。
3. 在结果面板中复制结果、替换原文、追加到文档、导出对话或继续追问。
4. 不想先选中文字时,按 `Option + Space` 打开快捷提问面板。

润色等默认替换动作不会直接静默覆盖原文。SnapAI 会先显示差异预览,你确认后才写回目标应用。

### 双模型对照

从当前结果打开双模型对照,先确认两个模型及将发送的对话和附件,再开始两路独立请求。
两侧分别显示流式回答、首字时间、耗时和错误,可单独停止;完成后查看文本差异,
选择一侧并复制。隐私与本地模式限制仍然生效。对照结果暂不自动写回、保存历史,
也不会替换主结果会话。

### 截图、阅读、自动化与会话增强

在快捷提问面板按 ⌘V 可粘贴纯图片。剪贴板同时有文字和图片时优先粘贴文字，可用图片按钮添加图片。选择 OCR 文字后只发送问题与识别文字，识别失败时可重试或手动切回原图。

![快捷提问面板](docs/screenshots/snapai-quick-compact.png)

- 截图可选择区域、窗口或主屏幕，发送前可裁剪；OCR 自动检测中英文并区分识别失败原因，默认保留原图，明确选择“原图 / OCR 文字 / 图文一起”。重试、换动作和换语言保留附件；发送前预览包含完整会话和图片，实际发送使用批准的消息快照。
- 网络完成后即可继续提问；“立即显示全文”跳过剩余逐字展示，完整回答不会误标为部分结果。打字机与自定义反馈遵守 Reduce Motion。
- Markdown 支持表格、长代码横向滚动与基础高亮、原始列表编号和嵌套；用户停止跟随后，完成排版尽量恢复正文相对阅读位置。
- 供应商模型行可覆盖视觉、推理、上下文窗口和 USD 单价，填写来源；缺失值继续使用标明来源的推断。
- Shortcuts 默认返回 AI 正文，也可选择 JSON 接收结果或稳定错误码，支持超时与取消。配置与错误格式见 [App Intents](docs/guides/APP_INTENTS.md)。
- 使用统计区分 API 返回的 token、手工单价估算费用和缺失用量，提供 TTFT、按日统计及月预算提醒。预算不是强制限额；严格兼容端点可关闭“请求 token 用量”；开启时正文确认完成后最多等2秒收集尾部usage。

- 会话仅在允许保存完整历史时保存在本机 SQLite；恢复全部轮次和原图不自动发送请求。可从已保存回复创建分支，手工确认摘要后压缩后续请求上下文并随时撤销。OCR-only 原图不会因恢复而上传。恢复会话不绑定旧文档，需复制结果或重新取词后写回。工作台和历史页的“恢复会话”入口可跨重启继续。

以上能力由 2.1.0 提供；模型输出质量、低版本系统和完整辅助功能人工验收的限制见发布说明。实施状态与验收证据见 [路线清单](docs/reports/IMPLEMENTATION_TRACKER_2026-10-02.md)、[固定任务与跨应用验收](docs/roadmap/ROADMAP_ACCEPTANCE_2026-10-04.md)和[性能记录](docs/roadmap/ROADMAP_PERFORMANCE_2026-10-04.md)。

### 界面语言

当前只有部分主路径接入英文资源,设置与诊断等位置仍有中文直写文案;尚不属于完整双语界面。

## 跨应用取词与写回

SnapAI 的主链路是:

1. 记录触发动作前的前台应用,作为后续写回目标。
2. 优先使用 Accessibility API 读取选中文字,成功时不会污染剪贴板。
3. 如果目标应用不支持 AX 直读,回退到模拟 `Command + C`。
4. 复制兜底前会快照用户剪贴板;如果剪贴板过大或格式过多,会取消自动兜底,避免破坏剪贴板。
5. 复制兜底最多重试 3 次,并尝试解析 `.string`、`public.utf8-plain-text`、UTF-16、RTF、HTML 和部分旧式 pasteboard 文本类型。
6. 捕获成功后,SnapAI 会显示结果面板,并保留原应用作为写回目标。
7. 替换前核对捕获时的源文、选区和目标身份；已知内容或目标变化时拒绝写回。剪贴板或服务菜单捕获无法完整核验时，需要再次明确确认；粘贴前也会检查剪贴板是否被其他操作改动，避免覆盖新内容。
8. 写回过程中会保护用户剪贴板,写回失败时会复制结果并给出诊断建议。

1.6.8 移除了旧版“按原文字符数发送 `Shift + Left`”的重选方式。这个旧策略在长文本、多行、Emoji、输入法、网页编辑器或部分 Electron 应用中容易选错范围,导致替换变成追加。

## 权限健康中心

菜单或命令面板中打开“权限健康中心”,可以查看:

- 辅助功能权限
- 屏幕录制权限
- 开机启动状态
- 签名状态和 quarantine 状态
- 快捷键注册状态
- 最近一次文本捕获、写回和 AI 请求诊断
- 最近一次自动更新安装日志

你可以复制精简诊断或完整诊断。诊断会尽量只包含状态、错误码、应用名和恢复建议,不会包含选中的原文或 AI 输出正文。

## AI 配置示例

| 服务 | 协议 | Base URL | 模型名示例 |
| --- | --- | --- | --- |
| OpenAI | OpenAI 兼容 | `https://api.openai.com/v1` | `gpt-4o-mini` |
| DeepSeek | OpenAI 兼容 | `https://api.deepseek.com/v1` | `deepseek-chat` |
| Ollama 本地 | OpenAI 兼容 | `http://localhost:11434/v1` | `llama3.1` |
| LM Studio 本地 | OpenAI 兼容 | `http://localhost:1234/v1` | `local-model` |
| Claude | Anthropic 原生 | `https://api.anthropic.com/v1` | `claude-sonnet-4-6` |

安全限制:

- 非本机 HTTP 端点会被拒绝,避免 API Key 通过明文网络发送。
- 本机 HTTP 仅允许 `localhost`、`127.0.0.1` 和 `::1`。
- API Key 使用本地 AES.GCM 加密存储,不会写入 UserDefaults、iCloud payload 或导出的动作库。
- Ollama 或 LM Studio 这类本地兼容服务通常也需要填写一个非空 API Key 占位符,例如 `ollama` 或 `lm-studio`。

## 隐私与历史

在“通用与隐私 → 隐私”中配置发送前预览和脱敏规则。“上下文”分组用于管理上下文包，“同步与迁移”提供配置管理。

- 发送前预览将提交给 AI 的内容
- 本地脱敏规则和规则测试
- 高风险内容强制预览
- 按动作关闭历史记录
- 历史仅元信息模式
- 历史搜索、收藏、删除、标签和按动作/模型/标签筛选
- 从历史创建上下文包

隐私模式会优先使用本地模型。若本地模型失败,SnapAI 不会静默切到云端模型,需要你明确选择或确认。

## 命令面板与自动化

按 `Command + K` 打开命令面板。方向键选择，回车执行，Esc 关闭。最近记录包含最多 30 条可重新打开的内容。全部命令包括以下项目。

- 动作和动作模板
- 模型和供应商
- 历史记录
- 上下文包
- 路由偏好和工作模式
- 常用设置开关
- 结果面板命令
- 权限健康和诊断命令

SnapAI 也支持 `snapai://` URL Scheme。常用示例:

```text
snapai://run?action=总结&text=需要处理的文本
snapai://translate?lang=en&text=你好
snapai://quick?action=翻译&text=预填内容
snapai://settings/workspace # 打开工作台，不发送请求
snapai://settings/ai        # 兼容旧链,打开 AI 模型页
snapai://settings/provider  # 打开 AI 供应商页
snapai://history
snapai://history?q=发布&tag=产品&favorite=true
snapai://palette
snapai://health
snapai://update
```

`run` 省略正文和单次选项时会打开提问面板。传入正文时请对参数值做 URL 编码，尤其是正文里的 &、# 和 %。URL 调用不会自动写回原窗口。

Swift 调用方可用 `try AutomationURLCommand.parse(rawString)` 或 `try AutomationURLCommand.parseOrThrow(url)` 获取具体错误。旧的 `parse(URL)` 仍会对无效链接返回 nil。用 `try AutomationURLCommand.quickInputURL(actionID: id)` 生成不含正文的提问链接。动作 ID 对应本机配置，同名模型请用 `provider` 指明供应商。

用 `try AutomationURLCommand.historySearchURL(matching: criteria)` 生成只读搜索链接。链接中可包含 `q`、`action`、`model`、`tag` 和 `favorite`。分享前请检查搜索词和标签中是否有敏感内容。普通 `snapai://history` 保留当前打开的历史筛选。

`history/export`、`history/context` 和 `history/clear` 每次只能执行一项。清空操作不接受筛选条件，并需要在应用中确认。开关请显式填写 `true` 或 `false`，例如 `snapai://toggle/redaction?enabled=true`。

## 应用内更新

菜单中选择“检查更新”。发现新版本后,SnapAI 会:

1. 由 Sparkle 读取 GitHub Release 附件中的 `appcast.xml`。
2. 在 Sparkle 标准窗口中展示版本和发布说明,按用户操作下载更新包。
3. 使用内置 `SUPublicEDKey` 验证更新包的 EdDSA 签名,并检查应用代码签名连续性。
4. 由 Sparkle 完成安装和重新启动。

自动检查默认关闭。每次发布都需附带 `appcast.xml`;签名 manifest 和 SBOM 继续
随包发布,用于人工校验与供应链检查,不参与当前应用内安装流程。旧 updater helper
的下载、替换与 `xattr` 行为不再代表 2.0.8 起的更新通道。

若安装目录不可写,建议把应用移动到 `~/Applications` 后再更新。

## 签名、辅助功能和本地密钥

macOS 的辅助功能权限与应用代码签名身份有关。若每次发布都使用 ad-hoc 签名或重新生成自签名证书,系统可能把新版本视为另一个应用,从而反复要求授权。

SnapAI 的推荐发布方式是:

1. 保持 `CFBundleIdentifier` 不变。
2. 使用长期固定的自签名 Code Signing 证书。
3. 每个 release 都使用同一个证书签名。
4. 保持 Sparkle EdDSA 密钥稳定,签名并回验 appcast 中的更新包;另外发布签名 manifest 供独立核验。
5. API Key 不再依赖 macOS Keychain,改由本机 Application Support 中的本地加密密钥存储保护。

本仓库提供本机自签名证书脚本:

```bash
./scripts/create-local-signing-identity.sh
```

正式构建不会回退到 ad-hoc:

```bash
SNAPAI_RELEASE=1 ./build.sh --release
```

注意:自签名不是 Apple Developer ID,也不是 notarization。首次从旧 ad-hoc 版本切换到稳定自签名版本时,用户仍可能需要重新授予辅助功能权限一次;之后只要证书和 bundle id 稳定,重复授权会明显减少。

### 本地加密密钥存储

SnapAI 不再把 API Key 写入 macOS Keychain,以避免非 Apple Developer ID 分发场景中每次更新后反复弹出钥匙串访问确认。新的密钥存储行为:

- master key 保存在 `~/Library/Application Support/SnapAI/Secrets/snapai-secrets.key`。
- provider API Key 以 AES.GCM 加密后保存在同目录的 `provider-secrets.json`。
- `Secrets` 目录权限会收紧到 `0700`,key 文件和密文文件权限会收紧到 `0600`。
- 配置导出、动作库导出、iCloud 同步和诊断文本都不会包含 API Key 明文。

这个方案主要解决“更新后反复授权钥匙串”的体验问题,并避免明文落盘。它不等同于 Keychain 的系统级隔离:如果同一 macOS 用户下的恶意进程可以读取你的 Application Support 目录,理论上也能同时读取 master key 和密文文件。请仍然保护好本机账户和磁盘。

## 常见问题

### 提示“未检测到选中的文字”

请检查:

1. SnapAI 是否有辅助功能权限。
2. 当前应用是否真的有可复制文本选区。
3. 目标应用是否拦截了 `Command + C` 或不暴露 AX 选区。
4. 权限健康中心中的“最近文本捕获”诊断。

可以尝试从目标应用的系统服务菜单触发 SnapAI,或使用 `Option + Space` 打开快捷提问面板手动输入。

### 润色后没有替换原文

确认差异预览中选择了“替换”。如果目标应用不允许自动粘贴,SnapAI 会把结果复制到剪贴板并提示手动粘贴。1.6.8 已移除旧版方向键重选策略,减少“替换变追加”的风险。

### 快捷键没有反应

请检查:

1. 动作是否启用。
2. 快捷键是否与其他动作或系统快捷键冲突。
3. 权限健康中心是否显示快捷键注册失败。
4. 必要时使用“恢复默认快捷键”。

### 每次更新后都要重新授权辅助功能

请确认 release 是否使用同一个固定自签名证书。不要每次用 `codesign --sign -` ad-hoc 签名,也不要每次重新生成证书。旧 ad-hoc 版本升级到稳定自签名版本时,第一次重新授权是正常现象。

API Key 已改为本地加密存储,不再依赖 macOS Keychain。旧版本保存在 Keychain 中的 API Key 不会在启动时自动读取,以免继续触发钥匙串授权弹窗;升级后请在设置页重新填写一次 API Key,之后会保存到本地加密存储。

## 开发与测试

项目是 SwiftPM 结构:

```bash
source scripts/configure-swift-toolchain.sh
swift build
scripts/run-logic-tests.sh
```

`build.sh` 和 release preflight 会自动探测完整 Xcode。若当前机器只有
Command Line Tools,而 `swift build` 报 `SwiftUIMacros` 缺失,先执行上面的
toolchain 配置;也可以直接设置 `DEVELOPER_DIR` 指向
`Xcode.app/Contents/Developer`。

本机 macOS smoke 检查:

```bash
scripts/run-macos-smoke-tests.sh
```

这组检查会运行逻辑测试、校验 `SnapAILogic` target 边界,并使用独立测试剪贴板,同时探测辅助功能和屏幕录制权限状态。release preflight 还会在构建后运行 app bundle 启动 smoke,使用独立设置与临时数据，确认 `SnapAI.app` 可通过 LaunchServices 打开、完成真实初始化并正常退出。它用于本机发版前验证,不建议放进无 GUI session 的默认 CI。

离线流式与 App 生命周期回归：

```bash
scripts/run-streaming-runtime-tests.sh
scripts/run-app-runtime-tests.sh
```

使用独立演示数据查看界面（仅 Debug 构建包含预览入口）：

```bash
scripts/run-ui-preview.sh settings light
scripts/run-ui-preview.sh result dark
scripts/run-ui-preview.sh history light
```

该脚本明确构建 Debug 并在 bundle 中记录配置。内存快照使用
`scripts/profile-runtime-memory.sh <pid> <label>`,输出中会附带构建配置;
预览不包含真实 provider 网络请求,不能与 Release 应用的性能数据混用。

本地构建 `.app`:

```bash
./build.sh
```

Codex 桌面环境可直接使用项目 Run action;其统一入口也可以手动执行:

```bash
./script/build_and_run.sh --verify
```

正式打包前检查:

```bash
scripts/preflight-release.sh --require-clean
```

生成 release zip、Sparkle appcast、签名 manifest 和 SBOM:

```bash
SNAPAI_RELEASE=1 ./build.sh --release
SNAPAI_RELEASE=1 scripts/package-release.sh X.Y.Z
```

将 `X.Y.Z` 换成 `Resources/Info.plist` 中的版本。正式 release 需要
`SNAPAI_MANIFEST_PRIVATE_KEY` 指向 manifest 签名私钥,以及已配置的 Sparkle EdDSA
私钥;完整步骤见 [发布流程](docs/releases/RELEASE_PIPELINE.md):

```bash
export SNAPAI_MANIFEST_PRIVATE_KEY="$HOME/.snapai/snapai-manifest-private.pem"
```

## 许可证

本项目采用 [MIT License](LICENSE)，详见仓库根目录的 `LICENSE` 文件。
