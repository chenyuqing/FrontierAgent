# FA iOS 0.3.1（15）· Fathom 搜索

本版本更新 Frontier 原生 iOS 客户端源码，可在 iOS 17+ 使用 Xcode 构建并以自己的开发团队签名。
GitHub 不附个人开发签名 IPA；本次 Release 不提供 TestFlight 或通用安装包。

## 更新

- 可选接入 Fathom Search API，支持服务默认、Google、Bing 和 Google + Bing 搜索。
- 在“模型与设置 → 联网搜索”输入服务地址和 API Key，显式保存设置；Key 单独保存在 iOS 钥匙串。
- 测试按钮使用文档中的最小请求 `/search?text=golang`；可选自动、Google、Bing 或双引擎专用路径。测试会实际请求 Fathom，可能产生服务商费用。
- 搜索结果仍只用于定位来源；正文优先用 Fathom Extract 读取，失败时按设置回退到 WebKit。
- Fathom 搜索失败时可回退 Bing / DuckDuckGo；拒绝重定向，来源只接受公开 HTTPS 地址。
- 包含 0.3.0 的 PDF 文字层导入、报告 PDF 导出、研究步骤状态与失败后继续等功能。

## 验证

- iOS 核心、Codex CLI / relay、设置、阅读位置、删除状态及预览检查通过（Fathom 调整后 197 项核心检查）。
- Fathom fixture 覆盖 API Key Header、引擎路径、来源过滤、去重、正文提取与认证错误。
- 实际服务核对：文档最小请求 `GET /search?text=golang` 返回 **HTTP 200、10 条结果**；专用 `/google/search` 返回 **HTTP 200、5 条结果**。`/bing/search` 在 50 秒客户端时限内无响应，`/mega/search` 返回 HTTP 502。服务商接口与上游引擎状态可能不同。
- iOS Simulator Release 构建通过；维护者 iPhone 12 覆盖安装并启动，设备清单核实为 **0.3.1（15）**。Release 页面不附带个人开发签名 IPA。
- 手机此前的“测试搜索”使用查询 `FrontierAgent`，服务端耗时或上游波动时会出现 HTTP 504。现在测试按钮改用文档示例的 `golang` 查询，并按所选引擎使用文档路径。
- 测试 Key 仅用于当次手动 API 验证，没有写入日志、仓库或 App 配置。
