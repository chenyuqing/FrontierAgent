# FA：Android 0.6.0 / iOS 0.2.3 / macOS 0.1.0

2026-11-29 · 原生 Android / iOS，手机可独立调用用户配置的模型；追加原生 macOS 客户端 DMG。

## 下载与安装

- **大多数安卓手机**：下载 `FrontierAgent-android-0.6.0-arm64-v8a.apk`，约 122 MiB。
- **需要 x86_64 的设备或模拟器**：下载 `FrontierAgent-android-0.6.0.apk`，约 241 MiB，包含 ARM64 + x86_64。两包应用功能相同。
- 最低 Android 8.0（API 26），要求 64 位系统。APK 沿用本项目开发签名，可覆盖安装此前同签名版本；不含模型账号或额度。
- **Apple Silicon Mac**：下载 `FrontierAgent-macos-0.1.0-arm64.dmg`，要求 macOS 14+。这是原生 SwiftUI 客户端，**需另配本机 Python 运行环境**，未捆绑 Python 或 Codex CLI；没有 Intel 包。包内有中文安装说明、Applications 快捷方式、LICENSE / NOTICE 与源码提交记录。
- Mac 包只有 ad-hoc 签名，未经过 Apple 公证。被系统阻止时，核对来源后可在「系统设置 → 隐私与安全性」为此应用选择「仍要打开」。完整步骤见 [Mac 安装说明](https://github.com/chenyuqing/FrontierAgent/blob/macos-v0.1.0/macapp/README.md)。Mac 源码对应独立标签 `macos-v0.1.0`；此 Release 原有移动端标签和 APK 保持原版本。
- **iOS 0.2.3 (5)**：本标签包含 `iosapp/` 原生 SwiftUI 源码与构建说明，最低 iOS 17。GitHub 自动提供的 Source code 压缩包包含两端完整项目。当前不提供通用可安装 IPA，也未上架 TestFlight；个人开发签名包不公开分发。
- `SHA256SUMS.txt` 可用于核对下载内容，例如 `shasum -a 256 -c SHA256SUMS.txt`。

## 本次更新

- Mac Settings 增加 ego-browser 优先选项、手动检查和命令路径；研究引擎通过本机浏览器检索资料。共享调用层兼容 Windows 进程启动与取消，但本次不提供 Windows 原生安装包。
- 两端发送消息和回复都支持一键“复制”，保留完整文字、代码、Markdown、换行及 emoji，并显示复制反馈。
- Android 补齐多个对话/生图模型组、独立加密密钥、首页切换、手动获取并搜索模型列表；打开设置与切换不自动请求列表。
- Android 支持直接 Responses，Chat Completions / Responses / 内置 Codex CLI 均传递“极高”推理强度。
- Android 对话可按需求调用独立生图模型，检查真实配置，预览、保存和分享生成图片；每轮限制四次，同一描述不自动重复生图请求。
- Android 失败、取消、中断后，可切换模型并重试原问题，保留草稿、对话和研究进度；狗头图标与 iOS 对齐。
- Android 继续使用前台服务；iOS 26+ 增加持续后台处理申请。获系统许可后回桌面可继续执行，系统拒绝或到期时明确提示并保留已有检查点。旧 iOS 只有短时保护。
- 修复安卓小横屏和紧凑窗口中新增模型切换行挤压输入区的问题。

## 验证与限制

- Android：157 项核心检查、35 项真实组件检查、8 组屏幕/字体共 621 项界面断言通过。
- iOS：146 项核心、82 项 CLI/转发、27 项设置检查通过；iPhone 真机验证发送/回复复制后粘贴原文，以及约 80 秒离线多步任务在后台完成。
- macOS：100 项核心检查与 3 项真实 Python 子进程握手 / ping / 退出检查通过；本机 FA 工具实调 ego-browser 读取网页通过，33 项浏览器相关检查通过。DMG 构建后校验镜像、App 签名、ARM64 架构和启动；未验证 Intel、最低 macOS 14 设备与其他 Mac，不将本机启动等同于 Apple 公证或所有机器可用。
- 共享浏览器调用层：[Windows / macOS 云端测试](https://github.com/chenyuqing/FrontierAgent/actions/runs/46243921072)各 6 项通过；Mac 设置页手动检测通过。Windows 测试使用本地命令 fixture，不代表完整 Windows 客户端或 Windows 真实浏览器已验收。
- 本轮模型和图片使用离线 fixture，没有调用用户付费接口。Android 真机、x86_64 运行、iPad、各服务商生图兼容性、长时间联网后台、锁屏和低电量仍待验证；系统强制结束后不能保证继续。
- 手机端是原生单代理研究流程，未移植桌面任意代码执行、PDF/Office 或 ego-browser。

源代码保留上游 Apache-2.0 归属，各组件许可见仓库 `THIRD_PARTY_NOTICES.md`；详细测试范围见 `docs/mobile/VERIFICATION.md`。
