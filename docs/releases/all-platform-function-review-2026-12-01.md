# 全平台功能复查 · 2026-12-01

复查源码：`codex/windows-bundled-runtime`，本轮功能修复截止 `501599f`。
范围为 Windows 0.2.1、当前 Mac 源码、iOS 0.3.1 源码和 Android 0.7.0 开发版，
以及共享 Python 引擎与富文本组件。本轮没有新建 Release，也没有修改既有标签或附件。

## 已确认并修复

| 优先级 | 平台 | 触发条件与原行为 | 修复结果 |
| --- | --- | --- | --- |
| P1 | Android | 已提交的主界面和核心测试引用未提交的 PDF、恢复类，干净检出不能完整编译 | 将主目录已有的 0.7.0 实现、依赖清单和许可证补齐到当前分支；原目录 23 份文件的哈希保持不变 |
| P1 | iOS | 运行期间继续输入下一条消息，模型状态回调用旧会话快照覆盖新草稿 | 草稿由界面持有；更新时合并并持久化最新草稿，只在首次提交时清空已发送内容 |
| P2 | Mac | 取消任务或任务异常后没有 final 事件，界面一直显示运行中 | task_end 正确结束任务，异常状态保持可见，允许下一次发送 |
| P2 | Mac | 审批取消、停止或任务结束后弹窗残留；模态弹窗挡住停止入口 | 按审批 ID 撤销窗口，终止状态清理审批，弹窗内提供 Stop Task；危险操作仍要求 yes |
| P2 | Mac | 选择旧会话只恢复引擎，界面保留另一会话内容；恢复的团队模式显示错误 | 优先加载完整 display_history、兼容 history；清理无关消息，并采用 hello 报告的实际模式 |
| P2 | Mac | 任务运行时切换会话、模式、模型或目录；旧进程事件污染新界面 | 运行期间禁止冲突导航，忽略已取消消费者和旧进程事件，切换目录时清理会话状态 |
| P2 | Mac | 未配置运行时、发送失败时先清空草稿；超大消息被后端拒绝后仍等待结果 | 成功发送后才清空；发送前校验 16 MiB 编码大小，包含 UTF-8、JSON 转义和换行 |
| P2 | Android | Fathom 搜索或正文请求中点击停止，连接断开被当成普通失败，继续启动备用浏览器 | 在服务请求、备用搜索和 WebView 加载之间沿用同一次取消状态，停止后立即退出 |

Mac 的生命周期和 iOS 草稿回归均在修复前失败、修复后通过。
Android 取消回归使用受控 HTTP 连接：旧实现因继续备用搜索而超时，修复后搜索与正文提取均及时取消。

## 各端实际验证

| 平台 / 组件 | 本轮执行结果 | 覆盖范围 |
| --- | --- | --- |
| Windows | 本地 34 项核心检查通过；沿用已发布版本的完整 Windows CI 证据 | 会话、模式、审批、配置、导出；发布 CI `46628387922` 已覆盖 36 项核心、WPF 交互、内置运行时、安装及卸载 |
| Python 桥接 | 55 项通过 | 控制通道、长输入、停止、bootstrap、浏览器转发、CLI 参数和模式选择 |
| Python CLI / 路径 | 147 项通过、6 项平台条件跳过 | CLI 传输、取消回收、模型切换、文件系统状态、路径与符号链接边界 |
| Mac | 113/113 测试项通过，Release 应用构建成功 | 新增生命周期、草稿、消息大小、历史恢复；实际子进程 hello、ping、shutdown；其中一项为显式跳过的线上模型占位项 |
| iOS | 197 项核心、96 项 CLI/转发、27 项设置、16 项定位、6 项删除、4 项草稿检查通过 | 研究/工具/文件、模型协议、恢复、设置及状态持久化；NativePreview 构建通过 |
| iOS 模拟器 | 应用构建成功，6 个选定 UI 场景最终通过 | 设置、换模型重试、会话定位、删除、网页触控/滚动，以及实际启动内置 Codex CLI 0.130.0 |
| Android | 184 项核心检查通过，ARM64 APK 构建和签名验证通过 | 研究循环、恢复、文件、取消、搜索解析/分页缓存、CLI 协议与网络转发 |
| Android 模拟器 | 233 项断言通过 | PDF/搜索/常亮 66，复制/模型组/后台 35，删除 9，导航 23，富文本 23，自适应布局 77 |
| 共享富文本 | 36 项检查通过 | 数学、表格、代码及 Markdown 解析 |

Android 使用专用 Android 15 ARM64 模拟器。66 项检查在最终取消修复包上重跑；其余五组
在同轮 0.7.0 包上通过。iOS 使用专用 iPhone 模拟器、iOS 27.2 和隔离配置。
首次 iOS 六项 UI 测试有五项通过；定位测试假设相反方向的滑动距离完全一致，停在第 11 轮
边界前导致断言失败。记录实际行坐标和截图后，增加短距离拖动进入该轮，再核对蓝点、自动
隐藏及回底，完整定位场景通过；没有为此更改产品的定位逻辑。

Python 两个路径测试在组合运行时失败、单独运行通过：Codex 模型切换测试留下了
TerminalSession 写入的环境变量。测试现在恢复这些变量，组合运行 147 项全部通过。
没有修改运行时路径授权规则，也没有将平台条件跳过计作通过。

Android PDF 测试生成 16 页 A4 报告，检查 45 段中文、公式、代码、宽表末列和最终结束标记；
逐页渲染查看，未发现文字截断、乱码或页码缺失。无文字层、损坏和超限 PDF 均拒绝导入。
这里只验证测试报告和边界用例，不代表任意第三方 PDF 的所有版式都能正确提取。

本地最终 APK：`androidapp/dist/FrontierAgent-android-0.7.0-arm64-v8a.apk`。
SHA-256：`34d31c7834c0398a3c8b4e14573357d82f75333ede4bd875a5e3e7b2dd782b95`。
这是本地测试产物，未作为新版安装包发布。

### 干净检出 CI

源码提交 `501599f8d5b64021274df36a9a4dd387bbc5f01f` 的 Mobile source checks
`46645145387` 全部成功：Ubuntu Android core 与 macOS iOS core 均通过。
CI 不下载 iOS 嵌入运行库；实际内置 Codex 启动由上述本地 iPhone 模拟器测试覆盖。
云端结果验证源码依赖完整性，不替代本地 APK 构建、界面操作或真机验收。

## 功能范围与剩余限制

- Windows 与 Mac 使用桌面 Python 引擎；移动端是原生单代理研究实现。不能把移动端的
  工具检查视为桌面多代理、任意代码执行或 Office 自动化的验收。
- 本轮模型调用与取消测试使用固定响应和临时配置；没有重复调用付费模型或 Fathom 账户。
  外部服务当前可用性、复杂真实研究质量和生图服务兼容性仍需真实服务验证。
- 没有操作物理手机或 Windows 实体设备，也没有完成最低系统版本、Android x86_64、
  iPad、长时间锁屏/后台和低电量测试。Android 标准 Gradle 构建仍未验证。
- Mac Release 构建仍有既有 MainMenu actor 隔离与 Selector 警告；本轮未调整菜单实现。
  会话恢复展示用户/助手文字与工具结果，尚未重建所有历史工具调用卡片及旧格式事件。
- Windows 0.2.1 已发布的构建不包含本轮移动端/Mac 源码修复；其他平台本轮没有升级发布版本。

## 复现入口

```sh
# Mac（FA_REPO 指向已有可运行 .venv 的检出；不用 FA_LIVE）
FA_REPO="$PWD" swift run --package-path macapp FrontierAgentCoreTests
swift build --package-path macapp -c release --product FrontierAgentApp

# iOS / 富文本（需完整 Xcode）
bash iosapp/Scripts/check.sh
swift run --package-path shared/FrontierRichText RichTextChecks

# Android（需 JDK 17、org.json，APK 构建另需 SDK 35）
python3 androidapp/test-core.py --jdk "$JAVA_HOME" --json-jar /path/to/json.jar
python3 androidapp/test-device.py --sdk "$ANDROID_HOME" --jdk "$JAVA_HOME" \
  --keystore /path/to/test.keystore --device emulator-5554 --build-only
# 仅在专用模拟器安装应用包之后运行；测试使用合成设置。
adb -s emulator-5554 shell am instrument -w \
  ai.frontier.mobile.test/ai.frontier.mobile.ImprovementsSmoke
```
