# FA 原生 iOS

SwiftUI 原生 iPhone / iPad 应用，最低 iOS 17。研究、文件、历史、设置和报告均由原生界面显示；
WKWebView 只用于访问资料网页。模型仍需联网访问用户配置的服务商，电脑可以关机。

## 研究示例、按需联网与对话定位（0.2.5 / build 8）

首页三个精选示例为美联储政策、Transformer / SSM 比较、欧盟 AI 责任监管；“更多研究示例”
展开两个医学专题。问题参考 Apodex 示例，已调整范围和证据要求。点击时按设备当地日期
生成明确时间范围，只填入草稿，不改变模式、不自动发送；保留原有通用研究入口。

普通对话按需搜索：明确要求查找、时效事实或不确定信息会引导模型调用 FA 的网页工具，
聊天、改写和翻译无需强制检索。联网问答优先查证，深度研究仍要求计划、证据、复核与报告。
无需另配搜索密钥；直接接口和内置 Codex CLI 都通过 FA 浏览器工具执行，独立于 CLI 自带搜索。
对模型误称“没有联网工具”最多纠正一次，真实联网失败仍保留原因，资料研究仍只读导入文件。

滑动对话时，右侧显示消息刻度，每个刻度对应一条用户发送的消息；点击跳到原位置，
蓝色标记按视口顶部阅读线归属当前提问轮次，长答复与研究步骤也会更新；摘要帮助确认目标。
长对话的刻度区可独立滚动，停下后自动隐藏。欢迎页从顶部开始，不显示会话导航。
离开最新内容时显示“回到底部”，点击后恢复跟随新回复；阅读历史期间新回复不会抢走阅读位置。
修正中文句子中 `**“需要”**`、`**"需要"**` 等带引号的加粗；复制、代码与转义文本仍保留原文。
设置页版本自动读取安装包中的版本号和构建号。

## 数学与表格显示（0.2.4 / build 6）

与 Mac 共用 `shared/FrontierRichText`，通过 SwiftUI / SwiftMath 原生显示行内和独立 LaTeX 公式。
表格各列宽度一致、遵守对齐标记、补齐缺列，长表和独立长公式可横向滚动。
代码保留空白，复制保留完整源文。数学渲染不依赖 WKWebView、CDN 或在线服务。
本版在 iPhone 模拟器检查实际聊天页面，并已在 iPhone 真机覆盖安装、启动；未发布 TestFlight。
设置页版本号与构建号自动读取安装包信息，避免升级后仍显示旧版文字。

## 复制消息与后台运行（0.2.3）

发送内容与模型回复（含研究报告）下方都提供“复制”，点击后显示“已复制”，复制完整原文、Markdown、代码、换行和 emoji。

iOS 26+ 会为用户启动的任务申请 `BGContinuedProcessingTask`，获准后退到桌面仍可工作，按实际完成的模型/工具步骤更新系统进度。FA 同时只运行一个任务，注册固定任务标识；系统拒绝时明确提示保持前台。系统取消或资源到期会停止并保留已有检查点，可回到应用重试。旧版 iOS 使用短时后台保护，不承诺持续运行。

iPhone 真机已通过发送/回复复制后粘贴原文检查，以及约 80 秒离线多步任务在后台完成的检查。测试在退到桌面 90 秒后回到应用，完成时记录的应用状态为后台；未测试长时间联网、锁屏、低电量或强制结束后继续。

## 模型组、手动获取列表与画图（0.2.2）

- 在“模型与设置”中分别添加多个**对话模型组**和**生图模型组**。每组独立保存名称、
  HTTPS 地址、模型与 Keychain 密钥；对话/生图分别选中，启动后恢复选择。
- 编辑模型组时填写地址和 Key，只有点击“获取模型列表”才请求 `/models`；打开设置、
  切换模型组或编辑连接不自动请求。“从 N 个模型中选择”支持搜索并使用已保存列表，
  手填仍可使用。不提供列表、鉴权失败、
  空数据与非 JSON 响应均显示明确原因。列表只表示服务商返回的模型，不保证调用权限或能力。
- 点聊天输入框上方的模型名称，只列出各模型组在设置中选定并保存的模型；完整服务商目录
  留在设置页。新组模型名称留空，旧版没有密钥的默认 `deepseek-chat` 占位会清除。
  请求运行时不能切换。
  跨模型切换保留对话和研究证据，同时移除旧服务商的专有推理字段。
- 推理强度支持接口默认、低、中、高、极高（`xhigh`），独立保存到每个对话组。
  直接 Chat Completions、Responses 与内置 CLI 均传递所选强度；具体模型需支持该档位。
- 生图组使用兼容 `POST /images/generations` 的独立接口，不经过 Codex CLI。对话模型可使用
  直接接口或内置 CLI，通过 FA 的 `generate_image` 工具调度生图。默认不传模型专用参数，
  可另选尺寸和 Base64/URL 返回格式；不支持仅提供 Gemini 原生协议或异步任务协议的服务商。
- 添加并启用生图组后，对话模型根据上下文识别图片、封面、海报等需求，整理描述后直接
  调用 FA 生图工具；无需用户指定工具名。普通文字问答不强制配图。研究时也可制作
  插图，但生成图不能当作事实证据。支持 PNG/JPEG/WebP，每次一张，本轮最多 4 次请求；
  失败不自动重试相同描述，避免重复费用。
- 每轮按本机配置区分可用、未配置、未启用与缺密钥，不为检查能力请求服务商模型列表。
  生图工具在未配置时返回“你没有设置生图模型”的设置提示。已配置却出现常见的错误
  能力拒绝时，在展示前纠正一次；仍不调用则说明对话模型未调度工具，不伪造图片。
  实际接口失败保留具体原因；此机制不改变内容限制。
- 图片在聊天中显示，按“保存或分享”导出；也可在“资料 → 报告与生成文件”查看。
  原图存于当前会话 `outputs/images/`，缩略图在后台解码，不把 Base64 塞进对话历史。
- 原有 `connection.json` 与钥匙串 Key 自动迁移为“默认对话”，原文件保留。
  新文件 `model-groups.json` 不包含密钥，更新安装保留会话和资料。
- 图标来自用户提供的 `Design/dog.png`，裁切上方正方形，生成 1024px 无透明通道的应用图标。

## 失败后重试（0.2.2）

接口报错、停止或任务中断后，输入框上方显示“重试上次请求”。先切换到可用的模型，再点重试即可；
使用当前模型重发原请求，保留已有对话、研究证据与进度，不重复插入问题，也不覆盖正在编辑的新草稿。
失败状态随会话保存，旧版已失败的会话也可恢复入口。成功后按钮隐藏，运行中不可重复点击。

已通过核心/AppModel fixture 与 iPhone 真机界面测试：模拟 A 失败 → 切到 B → 点击重试 → 成功，
原问题仅出现一次；研究测试另确认保留已有资料步骤。未调用付费模型。

## 调用方式

设置里提供直接 Chat Completions、直接 Responses，以及 **内置 Codex CLI**。
CLI 模式通过 OpenMinis/ish-arm64 解释运行官方 Codex 0.130.0 ARM64 Linux musl 程序。
它在 App 进程内运行，不需要电脑、外部 Minis/iSH 应用、Node、Python 或终端界面。

Codex 负责模型推理，返回有约束的 FA 工具请求；同一个 `AgentEngine` 执行规划、搜索、
阅读、证据记录、复核和最终报告。普通总结不能绕过研究完成条件。
CLI 自带 shell、浏览器、插件等工具关闭；原生转发层还将请求中的 CLI 工具声明清空、
设为不调用 CLI 工具，避免 0.130.0 默认提供的 update_plan 等动作截走 FA 流程。
模型、上下文和结构化输出约束仍来自真正 CLI。网页搜索由 FA 的资料浏览器承担。

设置页的“检查内置 Codex”会真正运行 `codex --version`，无需 API Key、不调用模型。
首次准备、离线自检和模型推理会显示当前状态。模型组内的“测试工具调用”另外检查服务商；
测试可停止，关闭设置或进入后台会取消测试。HTTP 401/403/404/429、断网、证书错误、
错误响应格式和未完成事件流分别显示可操作的提示，不显示服务商原始错误内容。

运行资源实测约 179 MiB（未压缩，主要为官方 CLI），宿主内核静态库约 1 MiB。
设备应用约 185 MiB，开发签名 IPA 约 78 MiB；耗电和速度未做基准测量。版本固定在参考 skill 已报告可运行的 0.130.0，不能保证
要求更新 CLI 的第三方服务兼容。API Key 存入 Keychain；此版未实现 ChatGPT OAuth 登录。

## 构建

完整 Xcode、iOS SDK 和 Apple Silicon Mac：

```sh
python3 iosapp/Scripts/prepare_codex.py --platform all
bash iosapp/Scripts/check.sh
bash iosapp/Scripts/build.sh simulator
# 或：bash iosapp/Scripts/build.sh device-unsigned
```

`prepare_codex.py` 校验固定下载哈希，在项目 `.runtime-build` 内安装固定构建工具，
生成 macOS/ARM64 iOS/ARM64 iOS 模拟器静态库及最小运行资源。不开启 JIT。
第一次需要网络下载；CLI 从 OpenAI 官方 npm 平台包提取，校验归档与二进制 SHA-256，
不安装 Node。后续复用校验通过的缓存。源代码和构建修改见 `Runtime/`。
每个运行库记录源码与产物哈希，打包前同时校验 CLI、文件系统和选定平台的运行库，
源码变更后必须重新构建。只构建设备可用 `--platform iphoneos`，模拟器用
`--platform iphonesimulator`；设备构建不再强制要求模拟器组件。

打开 `Frontier.xcodeproj`，选择自己的开发团队和设备后运行。
`FA_DEVELOPMENT_TEAM=你的团队ID bash iosapp/Scripts/build.sh archive` 只生成归档，不发布。
连接并信任 iPhone、开启开发者模式、在 Xcode 登录 Apple 账户后，可使用：

```sh
FA_DEVELOPMENT_TEAM=你的团队ID FA_DEVICE_ID=你的设备ID bash iosapp/Scripts/build.sh install
```

该命令签名、安装并启动应用，不会上传 TestFlight。未签名 `.app` 不能直接安装。`build.sh` 会拒绝缺少真实 CLI 或 iOS 运行库的构建，
避免生成看似支持 CLI、实际没有组件的交付包。

只有 Command Line Tools 时，可执行 `--platform macos` 验证同一运行桥接，
但不能生成 iOS 应用。缺少运行资源的开发构建会明确显示不可用，绝不转成直接 API 冒充 CLI。

## 验证

```sh
bash iosapp/Scripts/check.sh
swift run --package-path iosapp FrontierCodexChecks --version
swift run --package-path iosapp FrontierCodexChecks --integration
python3 iosapp/Scripts/verify_runtime.py --platform macos
```

`--integration` 使用真正 Linux Codex、嵌入内核和本地 HTTP 转发；上游 HTTPS 层替换为固定 SSE
响应，以验证完整 FA 研究流程，不消耗用户额度，不声称验证了某家第三方模型质量。
iOS 自动化包括 `Tests/FrontierUITests` 的界面、旋转、大字体与真实 CLI 离线自检，
以及 `Tests/FrontierRuntimeTests` 在应用进程内复用完整研究和故障恢复测试。模型与网页使用
固定数据，CLI、解释内核、本地连接与研究引擎真实执行。需完整 Xcode 和已安装模拟器：

```sh
FA_TEST_DESTINATION='platform=iOS Simulator,id=模拟器UUID' bash iosapp/Scripts/build.sh test
```

宿主验证已通过 146 项核心检查（包括模型列表、图片接口及工具流程）、82 项 CLI/转发检查、27 项模型组迁移/切换/持久化检查，以及真实 CLI 五轮资料研究测试；
真实 CLI 中途取消、HTTP 401、响应中断后可再次完成调用。另有七轮、十个 FA 操作的
网页研究测试：一次搜索失败后换查询，读取两个站点、记录两条原文证据、复核并保存报告。
网页和模型响应均为固定测试数据，此测试不代表实时搜索网站或第三方接口可用性。
公开验证摘要见 [验证记录](../docs/mobile/VERIFICATION.md)；本地完整记录在 `dist/verification.json`。
新增真实 CLI 五轮生图调度测试：验证 `xhigh` 进入实际上游请求、错误能力拒绝被纠正、
FA 生图工具保存真实 PNG，以及未配置时返回设置提示。运行
`swift run --package-path iosapp FrontierCodexChecks --integration --images`；模型与图片均为固定测试数据。

已安装并完成 Xcode 27.2 首次初始化，iOS 27.2 SDK 的设备与模拟器 ARM64 编译通过。
0.2.2 设备应用约 185 MiB，最低 iOS 17。已用用户开发团队签名，通过 USB 安装并启动在 iPhone 12
（iOS 27.2.1）；手机设置页实际显示 `codex-cli 0.130.0` 离线自检通过。
真机界面测试已通过设置入口、新增对话/生图组、首页只展示保存模型且没有默认模型、
“极高”选择与保存；另验证填入密钥、移开输入焦点、
重新打开已保存模型组都不获取列表，只有点击按钮才触发。测试用隔离配置，不访问实际服务商。
API Key 输入已避免触发系统的网站密码保存提示，仍独立存入本应用 Keychain。
本地生成的 `dist/Frontier-development.ipa` 为开发签名包，并非 TestFlight 或通用分发包；
公开仓库只提供源码，安装包与个人签名文件不提交。
完整研究流程在 macOS 宿主通过；iOS 模拟器首次系统迁移失败，测试未完成，
随后按用户要求优先真机安装。iPad、大字体旋转、真机完整研究与性能测试仍待完成。构建脚本会自动选用 `/Applications/Xcode.app`，不修改全局开发工具路径；
如使用其他 Xcode，可显式设置 `DEVELOPER_DIR`。
`dist/native-shared-*.png` 是 macOS 渲染的共享 SwiftUI 视图，不是 iOS 截图。

## 使用边界

- 服务商须支持 Responses、流式响应和 JSON Schema；“测试工具调用”验证真实 FA 工具请求。
- 原生本地转发仅监听 127.0.0.1，逐次随机令牌；真正 API Key 不进入 guest 环境。
  HTTPS 上游使用系统证书验证，拒绝重定向，保留真实 CLI 的身份请求头。
- CLI 每轮独立临时 HOME，限定请求大小、日志大小和超时；停止任务会停止 guest 进程。
- iOS 26+ 获系统许可后可持续后台运行；系统仍可能结束任务，已有检查点可恢复。旧系统只提供短时保护。
- 支持 UTF-8 文本、Markdown、CSV、JSON，每份输入最多 1 MB。PDF / Office 需先转文本。
- 报告支持标题、表格、列表、代码、引用和来源回看；导出报告及证据文件，保留研究版本。
- CLI 运行内核为 GPL 组件，分发时须同时处理对应源码和许可，见 `Runtime/Notices`。
