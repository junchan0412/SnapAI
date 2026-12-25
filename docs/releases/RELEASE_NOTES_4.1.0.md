# SnapAI 4.1.0

## 主要变化

- AI 服务商详情页新增独立的 User-Agent（UA）设置卡片，位置靠近连接配置，常用设置不再藏在高级参数中。
- UA 预设新增 Claude Code、Codex 桌面端、Codex CLI、ChatGPT 和 Antigravity，同时保留 SnapAI、浏览器、SDK 与 curl 预设。
- 模型选择与模型目录统一优先展示已启用模型，未启用模型继续可见并带有状态标记。
- 应用图标新增珍珠与轨道两款浅色白底主题，图标仍使用 SnapAI 自有的双气泡与星形构图。

## 验证

- `swift build` 通过。
- `scripts/run-logic-tests.sh` 通过。
- `scripts/run-streaming-runtime-tests.sh` 通过。
- `scripts/run-app-runtime-tests.sh` 在一次并行运行中出现既有 Markdown 长文滚动断言的偶发失败，随后基线 4.0.0 复跑通过，未观察到本次改动引入的运行时回归。
