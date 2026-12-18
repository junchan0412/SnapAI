# SnapAI 2.6.1

2026 年 12 月 19 日 · Apple Silicon · macOS 14 或更高版本

## OpenAI Responses API 与自定义 User-Agent

- **OpenAI 类服务商支持 Responses API（`/responses`）**：任意 OpenAI 兼容服务商（包括 OpenAI、OpenRouter、自定义中转与代理网关）均可在「连接配置 → 接口模式」中切换 `Chat Completions` 与 `Responses`。
  - 完整支持 `instructions`、`input`（多轮 `input_text` / `output_text` 与 `input_image` 图片输入）、`max_output_tokens`、推理模式（`reasoning`）以及 `response.output_text.delta` / `response.reasoning_summary_text.delta` / `response.completed` / `response.incomplete` / `response.failed` SSE 事件解码与缓存 Token 用量统计。
  - 实时端点预览自动切换为 `.../responses`，端点规范化自动剥离粘贴的 `/responses` 路径；连接测试也会按 Responses 规范校验 `/responses` 接口连通性。
- **服务商支持自定义 User-Agent (UA)**：在「高级连接参数与请求头」中新增 User-Agent 独立配置项与常用预设（系统默认、SnapAI 客户端、Chrome 浏览器、OpenAI / Anthropic SDK、curl 等），并同步应用到该服务商的流式对话、连接测试与模型列表拉取全部请求，内置控制字符与长度校验，可随配置安全导出、克隆与 iCloud 同步。

本版继续使用项目自签名证书，未经过 Apple 公证。已安装用户可从菜单栏选择「检查更新」。
