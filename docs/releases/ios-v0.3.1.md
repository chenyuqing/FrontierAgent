# FA iOS 0.3.1（14）· Fathom 搜索

本版本更新 Frontier 原生 iOS 客户端源码，可在 iOS 17+ 使用 Xcode 构建并以自己的开发团队签名。
GitHub 不附个人开发签名 IPA；本次 Release 不提供 TestFlight 或通用安装包。

## 更新

- 可选接入 Fathom Search API，支持服务默认、Google、Bing 和 Google + Bing 搜索。
- 在“模型与设置 → 联网搜索”输入服务地址和 API Key，显式保存设置；Key 单独保存在 iOS 钥匙串。
- 支持测试搜索。测试会实际请求 Fathom，可能产生服务商费用。
- 搜索结果仍只用于定位来源；正文优先用 Fathom Extract 读取，失败时按设置回退到 WebKit。
- Fathom 搜索失败时可回退 Bing / DuckDuckGo；拒绝重定向，来源只接受公开 HTTPS 地址。
- 包含 0.3.0 的 PDF 文字层导入、报告 PDF 导出、研究步骤状态与失败后继续等功能。

## 验证

- iOS 核心、Codex CLI / relay、设置、阅读位置、删除状态及预览检查通过。
- Fathom fixture 覆盖 API Key Header、引擎路径、来源过滤、去重、正文提取与认证错误。
- iOS Simulator Release 构建通过；维护者 iPhone 12 覆盖安装并启动，设备清单核实为 **0.3.1（14）**。
- 用户提供的测试 Key 用文档最小请求 `GET /search?text=golang` 实测返回 **HTTP 403**，响应类别为 `browser_signature_banned`，服务端标记 `owner_action_required`。未在日志或代码中输出或保存 Key；需 Fathom 服务方解除该 Key / 请求来源限制后才能验证真实搜索。
- 用户此前在手机“测试搜索”遇到 **HTTP 504**。它与本次开发机的 403 是不同失败，可能来自搜索上游超时；服务可用性及实际计费行为尚未通过真实成功请求验证。
