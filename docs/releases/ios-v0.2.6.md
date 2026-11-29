# FA — iOS 0.2.6（12）

本次更新 iOS 的任务运行与联网研究体验。Android 0.6.2、macOS 0.1.1 和 Windows 0.1.0
的现有安装包一并提供，版本与原发布文件保持一致，尚未加入本次 iOS 改动。

## iOS 更新

- 任务在前台运行时自动保持屏幕常亮，覆盖普通对话、联网问答、深度研究和工具调用。
  完成、失败、点击停止或离开前台时恢复自动锁屏；回到前台且任务仍在运行时恢复常亮。
  不需要改系统自动锁定设置，仍可手动锁屏。
- 修复研究读取网页时，空白嵌入框架或嵌入内容的 App 链接被误判为整页跳转失败的问题。
  主页面保留公开 HTTPS 限制。失败步骤显示来源网址（隐藏查询参数），便于定位原因。
- 直接接口与内置 Codex 对暂时断线、离线或超时最多自动重连两次，间隔 2 / 4 秒。
  只重发未完成的模型轮次，保留已有证据及成功的工具步骤；持续失败后仍可手动重试。
  认证、证书、协议错误及生图请求不自动重试。
- 内置 Codex 保留 3 分钟空闲超时，持续收到数据的模型推理最多允许 10 分钟，
  避免较长推理被原先总时限过早截断。

## 下载与安装

| 平台 | 版本 | 本页附件与安装说明 |
| --- | --- | --- |
| iPhone / iPad | 0.2.6（12） | iOS 17+；提供源码及 Xcode 构建脚本，需自行签名。本版已在维护者 iPhone 覆盖安装并启动；尚无 TestFlight 或通用 IPA。 |
| Android | 0.6.2 | Android 8.0 / API 26+；多数手机选 `FrontierAgent-android-0.6.2-arm64-v8a.apk`，通用 APK 另含 x86_64 CLI。 |
| Mac | 0.1.1 | `FrontierAgent-macos-0.1.1-arm64.dmg`；Apple Silicon、macOS 14+，需要另行配置本机 FA Python 运行环境。 |
| Windows | 0.1.0 预览版 | `FrontierAgent-windows-0.1.0-x64-Setup.exe` 安装版或 `.zip` 便携版；Windows 10/11 x64，需要 WSL2 及 FA 研究依赖。 |

Android 沿用原签名；Mac DMG 为 ad-hoc 签名、未公证；Windows 包未签名。
完整 Windows WSL2 + 实际服务商 + ego-browser 真机验收仍待完成。
附件带有 SHA-256 清单，以及 JLaTeXMath Android 0.2.0 对应源码；许可证与归属见仓库
`NOTICE` 和 `THIRD_PARTY_NOTICES.md`。

## 验证与边界

- 新增 3 项模拟器常亮生命周期测试通过，覆盖完成、失败、重试、停止、前台状态变化。
- 179 项 iOS 核心、96 项 CLI / 转发、27 项设置、16 项阅读位置及 6 项删除状态检查通过；
  NativePreview 构建通过。iPhone 的签名、USB 覆盖安装、启动及版本清单核对成功。
- 网页修复已通过 3 项 WebReader 回归，含真实美联储 FOMC 日历页面读取。
- 代码提交 `b0f70f652afe6c0156cb44cd1f7ec52b130055f8` 的
  [Mobile source checks](https://github.com/chenyuqing/FrontierAgent/actions/runs/46268497543) 已通过。
  本 Release 标签另包含发布说明文档，应用代码与该提交一致。

模型测试使用固定响应，不调用付费服务商。真实服务商长时间联网、锁屏后的研究与常亮
耗电尚未完成验收；系统后台限制、部分搜索访问限制及外部网页超时仍可能影响任务。
完整记录见 `docs/mobile/VERIFICATION.md`。
