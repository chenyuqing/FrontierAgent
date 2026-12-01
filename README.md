<p align="center"><img src="iosapp/App/Assets.xcassets/AppIcon.appiconset/AppIcon.png" width="112" alt="FA dog icon"></p>

# FrontierAgent · FA

**在电脑和手机上完成可追溯的研究：规划问题、检索资料、摘录证据、复核并导出报告。**

这是基于 [ApodexAI/FrontierAgent](https://github.com/ApodexAI/FrontierAgent) 开发的社区衍生版本，
由 [chenyuqing](https://github.com/chenyuqing) 维护。保留上游 Python/TUI 框架，新增原生
macOS、Windows、Android 和 iOS 客户端、Codex CLI 接入及移动端研究流程。本仓库不代表 ApodexAI 官方发行版。

[下载 Release：Android / Mac / Windows](https://github.com/chenyuqing/FrontierAgent/releases) · [安卓使用与构建](androidapp/README.md) · [iOS 使用与构建](iosapp/README.md) · [Mac 安装说明](macapp/README.md) ·
[开发日志](DEVLOG.md) · [验证记录](docs/mobile/VERIFICATION.md) ·
[贡献指南](CONTRIBUTING.md) · [上游说明](README.upstream.md)

## 当前版本

截至 **2026-11-29**，移动端可以独立运行，电脑可以关机；模型服务仍需联网，并由使用者配置接口与密钥。

| 平台 | 当前状态 | 最低要求 | 模型调用 |
| --- | --- | --- | --- |
| Android | **0.7.0**，原生 Java UI；模拟器验证 | Android 8.0 / API 26，64 位 ARM64 或 x86_64 | Chat Completions / Responses；设备内官方 Codex CLI 0.172.0 |
| iOS / iPadOS | **0.3.1 (15)**，原生 SwiftUI；iPhone 真机覆盖安装 | iOS 17，ARM64 | Chat Completions、Responses；设备内 Codex CLI 0.130.0 |
| macOS | **0.1.1 DMG**，原生 SwiftUI 客户端及 Python 桥接 | Apple Silicon，macOS 14+；另需本机 Python 3.12+ 环境 | 可配置模型；本机 Codex CLI |
| Windows | **0.2.0 源码 / CI 预览版**，原生 WPF；安装程序 / 便携 ZIP | Windows 10/11 x64；内置 FA、Python、Git/Bash，无需 WSL | 可配置模型；内置 Codex CLI 0.172.0 |
| 桌面终端 | 上游 TUI + 本分支扩展 | Python 3.12+；macOS / Linux | 可配置模型；独立 `run-codex.sh` 入口 |

Git 保存源码、构建脚本与验证摘要，Android APK、Mac DMG 和 Windows 安装程序通过 Releases 下载。
安装包、签名密钥及用户配置不提交到 Git。Mac DMG 未捆绑 Python，使用前需按安装说明配置
本机环境；当前仅 ad-hoc 签名，未经过 Apple 公证。iOS 尚未发布通用 IPA、App Store / TestFlight 版本。

## 手机端能做什么

- **三种模式**：普通对话按需联网，联网问答优先查证，深度研究整理计划、证据和报告。移动端内置网页查找与正文读取，无需单独配置搜索 API Key。
- **研究示例**：首页精选宏观经济、AI 架构和政策追踪，展开可见两个医学专题；参考 Apodex 示例并调整问题范围。点击填入可编辑草稿，按当地日期生成时间范围，保留当前模式，用户发送后才开始任务。
- **有状态研究**：拆分问题 → 搜索/阅读原文 → 保存摘录和证据 → 检查缺口 → 生成带引用报告。
  普通文字总结不能直接冒充研究完成；证据不足会明确说明局限。
- **资料研究**：导入 UTF-8 文本、Markdown、CSV、JSON 和带文字层的 PDF（保留页码）；支持文件检索、长文分段阅读、继续深化和报告版本。
- **可回查输出**：阅读 Markdown 报告、打开引用、查看保存的证据；从文件/资料页导出或分享，报告支持原生 PDF 分页、公式和宽表格。
- **设备内 CLI**：Codex 负责调用模型，FA 执行研究工具。手机不依赖电脑或外部终端 App。
- **本机保存**：会话和文件保存在设备；Android 用 Keystore、iOS 用 Keychain 保存模型密钥。

两端主要操作已对齐，系统后台能力仍有区别：

| 功能 | Android 0.7.0 | iOS 0.3.1 |
| --- | --- | --- |
| 深度研究、证据、报告、继续深化 | 支持 | 支持 |
| 普通对话按需联网 | 支持 FA 搜索与正文读取，直接接口 / CLI 均可调用 | 同左 |
| 研究示例 | 三个精选＋两个医学专题，日期动态生成 | 同左 |
| 失败后恢复 | 切换模型后点“重试上次请求”，保留原问题与研究进度 | 同左 |
| 多模型组与首页切换 | 对话 / 生图各自多个组；首页只显示各组保存选定的模型 | 同左 |
| 服务商模型列表 | 只手动获取，也可直接填写；打开和切换不请求 | 同左 |
| 对话生图 | 独立 Images Generations；自动检查配置，图片预览/导出/分享 | 同左 |
| 极高推理 | Chat Completions / Responses / CLI 传递 `xhigh` | 同左 |
| 数学与表格 | 原生 LaTeX 公式、对齐表格、横向滚动；保留原文 | 同左 |
| 对话定位 | 滑动显示用户消息刻度，蓝点跟随阅读轮次，点击跳转，停下自动隐藏；一键回到底部 | 同左 |
| 复制消息 | 发送内容、回复均有“复制”，保留完整原文 | 同左 |
| 删除对话 | 历史列表右侧删除，确认后清理该会话及其本地文件 | 同左；iPad 侧栏也有删除按钮 |
| 前台任务常亮、搜索备用入口、步骤耗时与恢复操作 | 支持 | 支持 |
| PDF 导入 / 报告导出 | 文字层按页提取 / 原生 PDF 分享 | 同左 |
| 退到桌面 | 前台服务继续运行，显示任务通知 | iOS 26+ 申请持续执行；获准后可继续，旧系统只有短时保护 |
| 自适应界面 | 手机 / 平板 / 横屏；模拟器验证 | iPhone / iPad 布局；iPad 验证待补 |

后台执行受系统资源、电量和用户操作影响，强制结束或系统回收后不能保证继续。
已保存检查点可返回应用重试；后台验证是离线测试任务，尚未验证长时间联网、锁屏和低电量场景。

手机端是原生单代理实现；桌面多代理、任意 shell/Python 执行、完整 PDF/OCR/Office 处理和 ego-browser 尚未移植到手机。
模型兼容性、工具调用质量和推理档位取决于服务商；联网搜索也受网站可用性影响。

## 界面

Android 0.5.0：手机与平板尺寸的模拟器界面，使用合成演示内容。

![Android phone and tablet](docs/mobile/screenshots/android-0.5.0.png)

iOS 0.2.2：iPhone 真机测试中，模型 A 失败后切到 B，输入框上方保留重试入口。

<img src="docs/mobile/screenshots/ios-retry-0.2.2.png" width="300" alt="iPhone retry button using selected model">

## 开始开发

```sh
git clone https://github.com/chenyuqing/FrontierAgent.git
cd FrontierAgent
```

**Android**：JDK 17、Android SDK 35 / Build Tools 35.0.0、Python 3.11+。

```sh
python3 androidapp/prepare-codex.py
python3 androidapp/build-apk.py --sdk "$ANDROID_HOME" --jdk "$JAVA_HOME" --abi arm64-v8a
```

省略 `--abi` 生成 ARM64 + x86_64 通用包。脚本生成本机开发签名，仅适合开发测试；正式发行需自己的签名流程。
官方 CLI 的版本与下载哈希固定在源码中，构建时下载，二进制不提交到 Git。

**iOS**：Apple Silicon Mac、完整 Xcode / iOS SDK；真机安装需要 Apple 开发签名。

```sh
python3 iosapp/Scripts/prepare_codex.py --platform all
bash iosapp/Scripts/check.sh
bash iosapp/Scripts/build.sh simulator
# 真机：使用自己的团队与设备 ID
FA_DEVELOPMENT_TEAM=YOUR_TEAM_ID FA_DEVICE_ID=YOUR_DEVICE_ID bash iosapp/Scripts/build.sh install
```

**桌面**：普通启动沿用 `run.sh`；Codex 使用独立入口，不修改 `.env` 中的默认连接。

```sh
./run.sh
FRONTIER_AGENT_CODEX_MODEL=your-model-id ./run-codex.sh
```

Codex 入口要求本机官方 CLI 已配置；应显式选择自己可用的模型。桌面资料检索优先使用 ego-browser，
配置和限制见 [桌面文档](apodex/README.md)。其他上游安装方式见 [文档索引](docs/README.md)。
Mac 和 Windows 设置提供 ego-browser 偏好、手动检测与路径设置。Windows 使用原生 WPF 界面，
0.2.0 在 Windows 原生运行内置 FA 研究引擎；安装与 Codex 登录步骤见 [Windows 说明](windowsapp/README.md)，
浏览器范围见 [桌面浏览器接入](docs/desktop-browser.md)。

## 项目结构

```text
androidapp/         原生安卓 App、研究引擎、CLI 适配、构建及测试
iosapp/             原生 SwiftUI App、研究引擎、内嵌 CLI 运行时桥接
macapp/             原生 macOS 客户端
windowsapp/         原生 Windows 客户端、内置运行时与安装程序
shared/            iOS / macOS 共用的原生 Markdown / 数学渲染
apodex/             桌面 TUI、配置与原生客户端桥接
frontier_agent/     上游框架及本分支模型适配
workflows/          ReAct / Agent Team 工作流
plugins/           桌面工具，包括 ego-browser 接入
docs/mobile/       移动端验证、开发状态与演示截图
DEVLOG.md          本分支开发过程与已知限制
CHANGELOG.md       保留的上游发布记录
```

## 验证与后续工作

- Android：157 项核心、35 项真实组件检查、8 组屏幕/字体共 621 项界面断言通过。真实安卓设备及旧系统仍待验证。
- iOS：146 项核心、82 项 CLI/转发、27 项设置检查；iPhone 真机通过重试、发送/回复复制与短时后台测试，并完成 Release 安装。
- macOS：100 项核心和 3 项真实子进程检查通过；DMG 验证与范围见 [Mac 说明](macapp/README.md)。
- 大部分移动模型测试使用固定响应，不消耗真实模型额度；历史真实 CLI 测试和具体边界见 [验证记录](docs/mobile/VERIFICATION.md)。
- 数学排版：Apple 共用解析器 20 项检查；Android 和 Mac 原生截图、iPhone 模拟器聊天截图；Windows 三种窗口宽度在云端验证。完整验证见 [本次发布说明](docs/releases/mobile-v0.6.1.md)。
- 后续计划：iPad/真机安卓适配验证、发布签名与分发流程、更多文件格式。

## 开源与致谢

保留上游 [Apache License 2.0](LICENSE)、作者归属和提交历史；本分支改动见 [NOTICE](NOTICE)、
[改动清单](docs/MODIFICATIONS.md) 和 [开发日志](DEVLOG.md)。新增自有代码按 Apache-2.0 提供，第三方组件按各自许可。

iOS 内核来自 [OpenMinis/ish-arm64](https://github.com/OpenMinis/ish-arm64)，参考
[codex-on-ish](https://github.com/OpenMinis/MinisSkills/tree/main/codex-on-ish)；包含 GPL 许可组件，
**不能把整个 iOS 二进制简单视为只有 Apache-2.0 许可**。具体版本、许可文本与源码说明见
[第三方组件说明](THIRD_PARTY_NOTICES.md) 和 [iOS Runtime Notices](iosapp/Runtime/Notices/THIRD-PARTY.md)。
发布包含这些组件的二进制前，需要同时提供对应源码与构建材料。
