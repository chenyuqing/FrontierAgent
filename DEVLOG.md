# 开发日志

本地 fork 的开发过程记录。上游的发布说明在 `CHANGELOG.md`，两者不重叠：

- `CHANGELOG.md` — 上游 ApodexAI/FrontierAgent 的 Keep-a-Changelog 发布记录，不要往里写本地改动
- `DEVLOG.md`（本文件）— 本地定制、原生客户端、以及每一处修复的根因与取舍

倒序排列，最新在最上。

---

## 2026-12-01

### 全平台功能复查：任务状态、草稿、历史与 Android 构建完整性

修复 Mac 任务取消/失败后不结束、审批窗口残留、历史只恢复引擎而不恢复聊天、模式显示错误、
运行中冲突导航和发送失败丢草稿；补齐与后端一致的 16 MiB 编码限制。113 项检查及 Release
构建通过。iOS 保留运行期间输入的下一条草稿并持久化，新增回归先复现再修复；核心与 CLI
检查通过，六个选定模拟器界面场景最终通过，包括实际启动内置 Codex。

Android 将主目录已有的 0.7.0 PDF、恢复实现和依赖补齐到分支，修复干净检出的编译缺失；
原目录 23 份文件哈希保持不变。另复现并修复 Fathom 取消后仍启动备用浏览器的问题。
184 项核心、233 项模拟器断言通过，ARM64 APK 构建及签名验证通过，16 页 PDF 逐页检查。
Python 组合回归的两项失败来自测试环境未恢复，修复后 147 项通过、6 项平台条件跳过；
桥接另有 55 项通过，Windows 本地核心 34 项通过，共享富文本 36 项通过。
源码 `501599f` 的 Mobile source checks `46645145387` 全部成功，确认 Ubuntu Android
核心与 macOS iOS 核心在干净检出后通过；嵌入 CLI 和界面另由本地模拟器检查覆盖。

本轮未发布 Release。覆盖范围、失败分析和剩余限制见
[全平台功能复查](docs/releases/all-platform-function-review-2026-12-01.md)。

### Windows 0.2.1 预览版发布

Windows 客户端、安装器和便携包统一升为 0.2.1，纳入本轮功能复查的长输入、会话恢复、
模式一致性、启动阶段停止和审批窗口修复。运行时版本不变。
源码 `a444891` 的完整 Windows CI `46628387922` 全部通过，包含 Windows 核心 36 项、
Python 桥接 44 项、原生交互、私有运行时、安装后会话恢复及卸载。
下载后校验应用版本、源码提交及全部 11641 个运行时文件；创建指向该构建提交的
`windows-v0.2.1` 预览 Release。发布前后五个附件的大小和 SHA-256 均一致。
验收和产物记录见
[Windows 0.2.1](docs/releases/windows-v0.2.1-preview.md)。

### Windows 功能复查：长输入、会话恢复与模式一致性

实测约 1.6 万中文字符的 JSON 命令超过 asyncio 默认 64 KiB 行上限，会使研究进程退出。
控制通道改为 16 MiB 有界帧，整帧丢弃超限输入并继续接收后续命令；客户端发送前检查编码后
大小，浏览器结果过大时返回可处理的工具错误。关闭信号现在能唤醒正在等待 stdin 的通道。

旧会话恢复会使用保存的模式，原界面却允许选中另一个模式。现在会话记录 hello 中的实际模式，
旧记录可从标准 session ID 迁移；已有会话显示固定模式，新建研究可选择深度或团队。
切换历史期间锁定发送与导航，避免旧进程退出期间开始的任务绑定到另一个会话。

桥接启动先保存初始 checkpoint，再发送 hello，修复首轮尚未完成就断开后无法恢复的问题。
取消任务只发送一次 task_end，并显示停止状态；首页首次使用文案同步到内置 Windows 环境。

第一批修复 `084b6bc` 的 Windows CI `46589083861` 全部通过：Windows 核心 36 项、
Python 桥接/启动/浏览器 43 项，以及安装后的长中文管道、超限拦截、两种模式的初始会话恢复
和既有安装/推理/渲染/卸载检查。本地 CLI 选择与参数检查另有 11 项通过。

继续复查修复启动期间“停止”先于 task 发出而失效的问题，任务提交结束前锁定会话切换。
审批窗口改为非模态，主窗口停止按钮保持可用；审批取消、超时、进程退出会撤销对应窗口。
过期审批响应只记录提示，不把任务标成失败；危险操作仍需输入 yes。加入真实 WPF 点击
开始后立即停止、审批确认/撤销及主窗口可交互检查，使用独立配置目录和安装包内引擎。
本地更新后的桥接与 CLI 回归 55 项通过，WPF 交叉编译零警告、零错误。
最终源码 `726c382` 的 Windows CI `46625947623` 全部通过：Windows 核心 36 项、
Python 桥接 44 项、原生窗口交互、内置推理、安装后交互/恢复及卸载。
完整问题与验证范围见 [Windows 功能复查](docs/releases/windows-function-review-2026-12-01.md)。
此次修复已随 Windows 0.2.1 预览版发布，发布构建和附件校验见上节。

### Windows 0.2.0 预览版发布

发布 `windows-v0.2.0`，标签指向已通过完整 Windows CI 的 `c48c882`。附件包括原始 EXE、
便携 ZIP、校验清单，以及 MinGit 51 个组件对应的 49 份上游源码归档与源码校验清单。
GitHub 远端大小和 SHA-256 均已核对。标记为预览版，保留未签名、实体设备和线上推理尚未验收的说明。
发布地址及完整校验记录见 [Windows 0.2.0](docs/releases/windows-v0.2.0-preview.md)。

### Windows 0.2.0：内置 FA、Python 与官方 Codex

Windows 原生 WPF 直接启动应用内 Python 3.12.10 和已安装的 FA wheel，移除 WSL 启动依赖。
构建使用固定 SHA-256 的 CPython、MinGit 2.52.0.windows.1 与完整 Codex 0.172.0 Windows 包；
FA 依赖从 uv.lock 导出并逐个校验，保留包许可和运行时文件校验清单。运行时与用户配置分离，
无需系统 Python、Node.js、Git 或 Codex。设置提供研究目录选择、内置环境检查、Codex 设备登录和登录状态。
旧 WSL 会话保留阅读与导出；新任务使用本地目录。安装位置移动或升级不依赖构建机虚拟环境路径。

原生适配包括无需开发者模式的会话目录、Windows 下载文件锁、Bash 兼容执行器、受限输出缓存、
Windows Job Object 回收整棵子进程树，以及大小写/斜杠不同的本地路径规则。
桥接使用原始 stdin 读取，避免匿名管道不能注册 IOCP，以及 GUI 保持管道打开时 Python
退出争用 BufferedReader 锁。Codex 调用显式关闭内置问答/计划等工具，工具循环由 FA 执行。

本地分组回归 69 + 101 + 208 项通过。Windows CI 清空开发工具 PATH，使用包内解释器测试
中文/空格路径、Office 文件往返、真实文件工具、两种工作流的本地 HTTP fixture、官方 Codex
Responses 请求、输入审批、超时回收和桌面桥接。模型 fixture 不消耗用户额度，不替代账号的线上验收。
CI 还覆盖渲染、安装后启动及卸载；Windows 实体设备体验和可信发布者签名仍待后续验收。

最终安装包基于 `c48c882`，Windows CI `46571816767` 全部通过；下载后核对两份产物 SHA-256
与 11641 个运行时文件，均匹配。包含登录窗口标准流配置修复及实际进程启动检查。
产物哈希、验证范围和已知限制见 [Windows 0.2.0 验收记录](docs/releases/windows-v0.2.0-preview.md)。

## 2026-11-29

### iOS 0.2.6（12）发布

新增 `ios-v0.2.6` 发布记录，收录前台任务常亮、网页子框架读取修复和模型断线恢复。
同页汇集现有 Android 0.6.2 APK、Mac 0.1.1 DMG 和 Windows 0.1.0 EXE / ZIP，
逐个核对原发布 SHA-256，保留平台原版本号并说明尚未同步本次 iOS 功能。
iOS 提供源码及构建脚本，不公开个人签名 IPA，也未发布 TestFlight。

### iOS 0.2.6（12）：任务运行期间保持屏幕常亮

任务开始后，仅在应用处于前台活动状态时关闭自动锁屏；任务完成、失败、用户停止，
以及应用进入非活动或后台状态时恢复自动锁屏。未停止的任务返回前台后恢复常亮。
使用任务生命周期与 SwiftUI scenePhase 联合管理，停止时立即释放，不等待网络取消完成，
防止刚停止又切回应用时重新开启常亮。初次进入页面也同步场景状态，不修改系统设置。

覆盖普通对话、联网问答、深度研究及其工具调用；连接测试不保持常亮。验证记录见
`docs/mobile/VERIFICATION.md`。本次只更新 iOS，不改变后台许可和网络重连策略。

### iOS 0.2.6（11）：网页子框架误判与模型断线恢复

从设备研究记录定位到美联储日历页读取失败、部分来源超时，以及内置 Codex 网络连接
中断。原网页确有空白嵌入框架；导航代理把任意框架的非 HTTPS 导航都当成整页失败。
现在区分主框架、嵌入框架和新窗口：允许空白嵌入页，拦截其他不支持的嵌入导航但不
终止主页面读取，保留主页面的公开 HTTPS 限制。失败工具显示去掉查询参数的来源网址，
并提示模型换来源，不把失败内容当作证据。

模型断线、网络不可用或超时只重试当前未完成轮次，最多两次，间隔 2 / 4 秒；可随时
停止，成功工具和已保存证据不重跑。原生 CLI 转发保留类型化错误，不再把服务连接中断
一律描述成手机断网。认证、证书、流格式错误和生图请求不自动重试。CLI 流总时限从
3 分钟延长至 10 分钟，保留 3 分钟空闲时限，CLI 进程额外留 1 分钟退出时间。

验证记录见 `docs/mobile/VERIFICATION.md`。实际第三方断线可能来自网络或服务商，
现有会话没有更底层的网络诊断，不能据此认定是哪一端故障；研究内的搜索访问限制和
网站超时仍会明确报告，不伪造成功。Android 与桌面没有改动。

### 最新 Release 补齐 Windows 下载

在 `mobile-v0.6.2` 附件中补充 Windows 0.1.0 x64 安装版 EXE 与便携版 ZIP，
沿用上一版原文件，核对大小及 GitHub SHA-256，并更新校验清单和发布说明。
Windows 仍是需要 WSL2 的 0.1.0 预览版，本次仅补齐下载入口，没有更新桌面功能或移动标签。

### iOS 网页触摸闪退（0.2.5 build 10）

真机 build 9 打开 GitHub Releases 后滑动回到桌面；两份崩溃记录均为主线程
`UIGestureRecognizer._delayTouchesForEvent` 中数组插入触发 SIGABRT。`AppModel` 在
SwiftUI `App.init` 创建 `WebReader`，同时过早创建 WKWebView。改为主线程首次显示或
执行网页操作时创建并保留，取消未启动的读取也不再隐式创建控件。保留检索、正文提取、
网页策略和已有页面状态；此修复未删除浏览标签，也未改动 Android。

新增离线长页面 UI 回归，真实点击按钮、滚到底部、切换标签并保留位置、再回到顶部。
旧实现能显示网页但点击不响应，修复后同一测试通过。设置 27、阅读位置 16、删除状态 6
项复测通过。测试基础设施曾出现辅助功能初始化超时和真机 runner 连接失败，未计为成功。
Release 0.2.5 (10) 签名、覆盖安装与版本核对完成；用户在同一 iPhone / GitHub Releases
页面手动复测，明确确认正常滑动、不再闪退。自动化网页测试在模拟器执行，不能替代所有
网站、系统版本和 iPad 的验证。开发 IPA 重建并核对 ZIP / 版本 / SHA-256。

### 移动端补充会话删除（Android 0.6.2 / iOS 0.2.5 build 9）

用户发现历史列表缺少删除入口。两端每条历史增加可见删除按钮，iPad 侧栏同样提供；
确认框明确删除对话、研究记录、导入资料副本、报告与生成图片，保留模型配置、密钥及
已导出文件。运行任务时禁止删除，删除当前会话后切换到新空白会话，避免后续保存复活旧数据。
按会话 UUID 限定删除范围，预检路径，递归删除不跟随内部符号链接。

追加验证：iOS 核心累计 170 项，另 6 项删除状态检查与 1 项模拟器删除 UI 测试通过；
Android 核心累计 175 项，9 项实际删除操作检查通过。UI 测试分别修正系统暴露重复
可访问按钮的定位方式，以及重复运行测试留下同名 fixture 的歧义，没有操作用户会话。
iPhone 最终 build 9 覆盖安装、启动并核验；两个 APK 以原签名重建，合入尚未发布的
mobile-v0.6.2 草稿，因此不覆盖既有公开版本。开发 IPA 重建并记录新哈希。

### Android 0.6.2 / iOS 0.2.5 (8)：研究示例、普通对话联网与消息导航

参考维护者提供的 Apodex 示例，首页加入美联储政策、Transformer / SSM 比较、欧盟 AI
责任监管三个精选问题，另将两个医学问题放入可展开专题。将过期的季度预测改为未来六个月，
在点击时按设备当地日期生成准确区间；提示核对原始证据、条件、相反结果与局限。只填入
可编辑草稿，保留当前模式，不自动请求模型；原有通用入口保留。欢迎页从顶部开始。

普通对话开放 FA 搜索和正文读取，按需查找时效或不确定事实；联网问答优先查证，资料
研究仍禁用网页工具。直接接口和内置 Codex CLI 使用同一 FA 工具目录，说明 CLI 自带
搜索关闭不影响手机浏览器。模型误称没有联网工具时最多纠正一次，真实失败不被掩盖。
同步修改两端模式菜单与说明，避免界面仍显示普通对话不联网。

两端滑动时显示用户消息刻度，点击定位，闲置隐藏，并可一键回到底部。iOS 使用实际消息
位置和顶部阅读线确定所属提问轮次，解决蓝点固定及长回复问题；正文与刻度使用不同定位
标识，修正底部 inset 计算。阅读历史时新回复不抢位置。共享 Apple 富文本修复中文邻接
双引号的粗体，同时保留转义、代码、链接和未闭合文本。设置版本读取实际安装包信息。

验证：Android 170 核心、23 导航/示例、23 原生富文本检查通过；200% 字体小屏及平板各
77 项界面断言通过。iOS 164 核心、82 CLI/转发、27 设置、16 阅读位置检查与共享富文本
36 项通过；模拟器两项实际 UI 测试通过，覆盖蓝点 11→10→11、跳转、闲置隐藏、回底和
示例填草稿。首次编译受旧 Swift module 缓存影响，清理构建后通过；原 UI 测试最后一次
惯性拖动实际越过轮次边界，改为明确点击最后问题验证，保留原双向滚动蓝点断言。

两个 APK 以原证书重建，iPhone Release 0.2.5 (8) USB 覆盖安装、启动并核对版本，开发
IPA 重建。未调用用户付费模型；本轮不代表真实外网服务商、安卓真机、iPad 或最低系统
均已验证。Mac / Windows 安装包继续使用已有版本，不把移动端更新误标为桌面发布。

### 桌面浏览器：Mac 设置入口与 Windows 调用层

Mac 增加 ego-browser 默认优先、手动检查安装和自定义命令路径，偏好持久化后传入新建/
恢复会话。检测只读取本机版本指南，不创建页面、不请求模型。原有研究优先级、权限审批、
用户接管、同一 TaskSpace 和失败后说明备用检索的规则继续生效。

抽出只依赖标准库的浏览器调用层，支持 Windows PATH / PATHEXT、桌面目录变量、批处理
入口与子进程树取消；脚本保持通过 stdin 传递，不拼进命令行，模型密钥不传给浏览器。
增加 macOS / Windows 云端子进程检查。尚未交付完整 Windows 客户端，也没有 Windows
真实 ego lite 登录环境的验收记录。

本机 33 项浏览器工具/调用层检查与 100 项 Swift 核心检查通过，FA 的真实工具调用读取
ego lite 网页成功。Mac DMG 在发布前合入这些改动，源码标签仍为 `macos-v0.1.0`。
GitHub CI `46243921072` 的 Windows / macOS 调用层各 6 项通过；Mac 设置页手动
点击检测显示就绪。云端使用 fixture，未登录 Windows 真实浏览器或验证完整 Windows App。
追加 Windows 管道旧编码下的中文检测结果回归检查，输出改用 JSON ASCII 转义；
`46244548413` 两平台各 7 项通过。此主分支修正不改写已发布 Mac 标签或安装包。

### macOS 0.1.0：补充可下载 DMG

在已有移动端 Release 追加 Apple Silicon / macOS 14+ 的原生客户端，文件名带版本与
架构。独立 `macos-v0.1.0` 源码标签记录这次构建，不移动已发布的移动端标签。
DMG 加入 Applications 快捷方式、中文首次配置说明、LICENSE / NOTICE 和精确提交号；
使用已有狗头图标。脚本检查架构、签名与挂载内容，退出时清理临时挂载。
生成图标不再作为源码跟踪，Release 构建映射源码路径并去除调试符号。

Mac 版仍通过本机 Python 子进程执行桌面研究任务，未捆绑 Python 或 Codex CLI。
只有 ad-hoc 签名，尚未 Apple 公证；这些条件已写入下载页和安装说明，不能按免配置
独立安装包宣传。原 `run.sh` 和 `run-codex.sh` 均无改动。

验证：97 项核心检查与 3 项真实 Python 子进程握手 / ping / 退出检查通过，未启用
付费模型请求。Apple Silicon / macOS 27.2.1 上检查首次启动设置界面和正常退出；
镜像完整性、包内签名和 ARM64 架构通过。Intel、最低 macOS 14、其他 Mac 尚未验证。


### Android 0.6.0 / iOS 0.2.3：消息复制、功能对齐与后台执行

两端发送内容与模型回复均有“复制”，写入完整原文并显示“已复制”。保留换行、代码、Markdown 与 emoji；iPhone 点击后实际粘贴核对，安卓另验证超过一万字的回复没有截断。

Android 补齐独立对话/生图模型组和加密密钥，迁移旧单连接；只手动获取目录、首页仅列已选模型，支持直接 Responses 和三种调用的极高推理。失败后切换模型可重试原请求，不重复问题，保留草稿和研究笔记。对话按配置调用生图模型，验证图片后保存，支持预览、导出和只读内容 URI 分享。使用已有狗头图标。

Android 沿用前台服务；iOS 26+ 接入用户启动的持续处理任务，按真实步骤更新进度，系统拒绝时提示保持前台，系统结束时取消并保留已有检查点。真机测试发现通配标识注册返回 false，改为单任务固定标识并在前台发起；真机获准并在桌面完成约 80 秒离线多步任务。旧系统保留短时后台保护。不能保证强制结束、低电量或资源紧张时持续执行。

验证：安卓 157 项核心、35 项组件、8 组屏幕/字体共 621 项界面断言通过。首次适配发现新增模型行挤压小横屏，改为键盘打开时收起模型/重试行后复测全部通过。iOS 146 核心、82 CLI/转发、27 设置检查通过，真机复制两项及后台一项通过；最终 Release 0.2.3 (5) USB 安装并核对设备版本，开发 IPA 重建。测试均使用离线 fixture，没有调用付费模型。详细范围与产物哈希见 `docs/mobile/VERIFICATION.md`。

发布前 GitHub Linux 检查发现旧隧道关闭断言与阻塞 accept 的描述符释放存在时序竞争；将测试改为两秒内必须拒绝连接，持续泄漏仍会失败。应用代码和 APK 不受此次测试修正影响。

### 公开开发基线与移动端功能对齐

按维护者要求整理到 `chenyuqing/FrontierAgent` 公开仓库，包含桌面扩展、Android 0.5.0、
iOS 0.2.2 源码、截图、构建脚本、验证摘要和历史开发记录。保留上游 Apache-2.0、归属与
可恢复的提交历史；新增第三方组件说明、贡献/安全指引。生成运行时、安装包、个人签名、
密钥、会话和构建缓存排除在 Git 之外；历史日志中的个人服务商细节已匿名化。

工作目录原先不含 `.git`。通过逐文件比较，选用最接近本地代码的上游
`e4cb2397109c957a2f99c3a5d850b9fc479dbef6` 作为恢复提交历史的父节点；不是声称已经合入
上游最新全部改动。此前日志提到的本地旧提交对象不可恢复，保留为历史记录。
后续已择取修复继续包含在本次源码快照中。完整改动范围见 `docs/MODIFICATIONS.md`。

两端功能尽量对齐：优先安卓多模型组、只手动获取列表、首页切换与失败重试，随后对话生图。
逐项状态记录在 `docs/mobile/PARITY.md`。公开前重跑安卓 141 项核心断言通过。

### iOS 0.2.2：切换模型后重试原请求

失败/停止请求随会话保存，输入框上方显示“重试上次请求”并标注当前模型。
切换后直接点击，不必再输入；保留原问题、未发送草稿、对话与研究证据进度。
旧版已失败的会话从最后用户消息恢复入口；成功后清除，运行中禁止重复点击。

146 项核心、82 项 CLI/转发、27 项设置检查通过。iPhone 真机隔离 fixture 测试通过：
A 失败 → 切 B → 点击重试 → 成功，原问题仅一条；截图确认入口可见。
Release 已签名、USB 安装并启动，设备清单确认 0.2.2 (4)。开发签名 IPA 重建并校验 ZIP，
具体范围见 `docs/mobile/VERIFICATION.md`；本次未调用用户付费模型。

### iOS 0.2.1：极高推理、按配置调度生图与首页模型精简

推理强度增加“极高”，直接 Chat Completions、Responses 和内置 CLI 均传递 `xhigh`。
对话模型每轮得到本机真实生图状态，区分未配置、关闭、缺密钥和可用；生图工具始终可
返回配置检查结果。提示模型按图片、封面、海报等任务需求调用独立生图模型。对常见错误
能力拒绝在展示前纠正一次；再次失败明确说明未调用工具。实际接口错误不触发生图重试。

首页切换仅展示每个已保存组在设置里选定的模型，不展开服务商目录；新增组不预填模型名。
迁移时清除旧版没有密钥、没有获取列表的默认 DeepSeek 占位，保留用户手动配置。

136 项核心、82 项 CLI/转发、22 项设置检查通过；真实 Linux CLI 五轮 fixture 测试确认
`xhigh` 到达请求、纠正能力拒绝后调度 FA 生图并保存 PNG，以及缺配置时返回设置提示。
测试未访问用户付费模型，不代表各第三方服务商均支持 `xhigh` 或生图协议。
真机最终三项界面测试通过：新增模型组与精简切换器、极高推理保存、模型列表仅手动获取。
切换器截图确认只出现已保存的测试模型，没有默认 DeepSeek 占位。
Release 已签名并通过 USB 覆盖安装、启动，设备清单确认 0.2.1 (3)。开发签名 IPA 已重新
生成并通过 ZIP 完整性校验，哈希与本次验证记录写入 `iosapp/dist/verification.json`。

### iOS 0.2.0：多模型组、手动获取模型、对话生图与狗头图标

原来的单连接设置升级为独立对话/生图模型组，UUID 绑定各组 Keychain 项；启动时迁移旧
连接和密钥。配置修改、删除、选中会落盘；运行中禁止切换。聊天页可搜索、切换组和组内
模型，跨模型调用时剔除旧服务商的专有推理内容，保留工具调用配对和研究笔记。

根据用户要求，模型目录只在点击“获取模型列表”时请求。打开设置、切换模型组、修改
连接均不自动调用接口，已保存列表可直接选择和搜索，仍可手填模型。请求可取消，
输入变化会清空旧列表；使用请求 ID 丢弃旧结果。兼容标准
`data: [{id}]`、`models` 数组和字符串数组；错误信息不包含服务端正文。

独立 Images Generations 客户端接入 FA `generate_image`，可由直接接口或内置 CLI 的对话
模型调度。支持 Base64 与 HTTPS 图片下载，下载不转发密钥；拒绝重定向、限制数据及像素
大小，校验真实图片格式。图片消息和原文件一起持久化，聊天/资料均可预览与分享，显示时
后台生成缩略图。未配置不开放生图工具；每轮最多 4 次，相同提示不重复计费请求。

用用户提供的狗头图片替换原先黑色图标资源，保留原图并用 Core Graphics 生成无透明通道
1024px 图标。版本更新为 0.2.0 (2)。124 项核心检查、80 项 CLI/转发检查、15 项模型组检查
及共享 SwiftUI 构建通过；Release 已签名、USB 更新安装并启动，手机清单确认版本 0.2.0。
模型/图片网络测试使用 URLProtocol 固定响应，未调用用户付费模型；真实服务商兼容性仍需
配置后验证。真机通过设置入口、新增两种模型组/切换与手动获取列表测试。测试发现 API Key
输入会触发系统“保存密码”提示，调整输入语义后复测通过。手动获取测试覆盖填写 Key、
移开焦点及重新进入已保存模型组，均不触发获取；点击按钮才进入请求路径。测试配置隔离，
不访问用户密钥或实际服务商。首次手动获取测试遇到设置按钮未打开页面，补充界面等待后通过。

### iOS 真机交付：签名、USB 安装与内置 CLI 自检

Xcode 首次初始化完成后，构建 macOS/iPhone/模拟器 ARM64 运行库；修复 iOS 不支持
非可选 `List(selection:)` 的问题，使用可选 Binding 连接侧栏。设备 Release 与模拟器
Debug 编译通过，78 项核心和 80 项 CLI/转发检查通过。构建脚本统一 ARM64，并增加
签名、安装、启动的 `install` 模式。

补充 iOS XCTest：复用完整真实 CLI 研究/恢复 fixture，并加入界面触发真实离线自检。
测试包已编译，但模拟器首次数据迁移失败，尚未完成运行；不能记为测试通过。

用户连接 iPhone 12、开启开发者模式并在 Xcode 登录后，使用其 Personal Team 签名；
USB 安装与启动成功，设备应用清单确认 Frontier 0.1.0 (1)。Device Hub 实际画面显示
“离线自检通过：codex-cli 0.130.0”。生成 `dist/Frontier-device.app` 与开发签名 IPA。
没有付费模型调用，没有上传 TestFlight；完整真机研究、iPad/大字体适配与性能仍未实测。


### iOS 构建环境：安装官方 Xcode

用户完成 Apple 网页登录后，下载并校验官方 Xcode 27.2（27B52）签名，安装到
`/Applications/Xcode.app`，确认 iOS 27.2 设备与模拟器 SDK 已存在。构建脚本优先使用
这个安装位置，不更改系统开发工具选择；首次启动未完成时给出明确提示。
当前仍被 Xcode 许可未确认拦截，需要用户完成本机首次启动，尚未执行 iOS 构建。

### iOS 0.1.0 补充：CLI 自检、停止恢复与接口故障提示

设置加入不需要 Key 的真实 CLI 离线自检、运行阶段提示、可取消的连接测试；关闭设置或
进入后台时停止测试。运行桥接改为进程级互斥，拒绝切换已绑定的 guest 根目录，避免不同
客户端清理或误读另一项调用的临时文件。取消后清理临时数据，后续任务仍能运行。

本地转发启动支持超时和取消，并释放监听回调。HTTP 401/403/404/429/5xx、断网、证书错误、
错误响应类型、损坏或截断的 Responses 事件流有明确提示；不透出服务商原始错误正文。
打包新增来源与二进制哈希、fakefs 数据库校验，可分别只校验设备或模拟器运行库。

78 项核心与 80 项 CLI/转发检查通过。真实嵌入 CLI 完成五轮资料研究、停止与错误后恢复，
并完成七轮十个 FA 操作的网页研究测试，包含搜索失败后换查询、两个来源原文证据及报告
保存。模型与网页使用 fixture，无付费调用，也不代表实时网站或第三方服务验证。
共享 SwiftUI/macOS 编译通过；iOS UI 测试已补充但未运行。官方 Xcode 下载页需要用户登录，
本机仍无 iOS SDK，因此尚未生成或声称可安装 IPA。

### iOS 0.1.0：原生 SwiftUI 与设备内 Codex CLI

新增独立 `iosapp/` 项目，最低 iOS 17，iPhone/iPad 自适应原生界面、会话/文件/证据/报告、
Keychain 模型凭据。实现与 Android 目标一致的有状态研究循环：规划问题、读取来源、连续原文
证据、复核缺口、报告引用和版本导出，普通文字不能冒充研究完成。

参考用户指定的 `OpenMinis/MinisSkills/codex-on-ish`，采用固定版本 `ish-arm64` 内核和官方
Codex CLI 0.130.0 aarch64 musl 程序。原生 SwiftUI 调用 C 桥接，解释器关闭 JIT，最小
Alpine 资源仅包含 BusyBox/musl。没有移植完整 Minis UI、Node、Python、版本伪装或证书替换。
CLI 官方 npm 平台归档、二进制、内核、Alpine 均记录固定哈希；原始许可随资源打包。

原生网络转发只监听 loopback，每轮随机令牌，真正 Key 保留在原生侧；上游 HTTPS 使用系统
验证并拒绝重定向。保留实际 CLI 请求头、模型上下文及输出约束，清空 CLI 原生工具声明，
由 FA 执行结构化工具请求。测试修复 CLI 会话头下划线被误拒及虚拟内存预留计数误触限问题，
内存监测改用内核支持的实际进程 footprint。增加停止/超时/输出限额与失败提示。

宿主验证：共享 SwiftUI 编译通过；78 项研究核心检查、32 项 CLI/转发检查通过；真实内嵌
CLI 返回版本号，完整五轮 fixture Responses 研究生成并保存引用报告。网络 fixture 不消耗
第三方模型额度，不能代表服务商模型质量。C 桥接实测启动、取消、重复执行均通过。
运行资源未压缩约 179 MiB，宿主内核静态库约 1 MiB；不是 IPA 安装体积。

当前 Mac 仅有 Command Line Tools，缺完整 Xcode/iOS SDK/模拟器与签名，因此没有生成 IPA，
iOS 构建和真机性能未验证。提供固定依赖构建、缺组件校验、Xcode 工程和未运行的 UI 测试。
截图均明确标为 macOS 共享 SwiftUI 视图。桌面启动脚本与 Android 安装包未改动。


### Android 0.5.0：界面重设计与安卓屏幕适配

根据用户对界面观感和不同规格设备的要求，重做原生界面：暖白背景、石墨色主按钮、橙色重点、
统一线条图标和卡片。首页增加问题入口，过程信息按连续工具活动折叠，报告改善阅读层级，
文件按成果与导入资料分组；模型设置、历史、证据和原文弹窗统一样式。

布局按窗口宽高切换底部导航或侧栏，大屏限制阅读宽度。短横屏使用紧凑导航，避免第三个入口溢出；
支持系统字体放大、横向滚动的表格/代码/输入选项、系统栏/开孔/IME 避让。极矮横屏且键盘较高时，
优先保留输入与发送，收起辅助区域；键盘退出后恢复研究卡和继续深化入口。
Activity 重建保留页面、草稿、阅读位置和过程展开状态。未改动研究引擎、CLI 二进制、桌面启动脚本或凭据。

新增独立 AdaptiveSmoke 与 test-ui.py，使用合成研究内容检查实际控件布局、键盘、来源交互、弹窗和旋转，
不消耗模型额度。最终验收覆盖与安装包签名/哈希记录见 `androidapp/dist/verification.json`。
版本递增为 0.5.0 / 6，最低 Android 8.0、ARM64 / x86_64 和原开发签名沿用。

0.5.0 最终验证：8 组尺寸/字体与开孔 + 三键导航共 734 项界面断言通过，含 200% 字体和实际旋转。通用包完整设备回归第二次通过；第一次联网步骤返回空正文，保留失败记录，未因此更改引擎。最终两包代码/资源一致，签名与 0.4.0 相同，已安装包哈希与交付文件一致，无运行时崩溃记录。

### Android 0.4.0：导入资料研究、继续深化与引用查证

用户要求继续补充适合手机的功能。本版增加“联网与资料 / 仅导入资料”研究范围，
仅资料范围从模型工具列表和执行入口同时关闭网页访问；每个问题必须有 inputs 原文证据，
不再要求文本分析完成两个网站的检索。报告自动注明没有外部核实，生成的 outputs 不代替导入原文。

文件工具增加大小写不敏感的字面检索和结果翻页，默认检索 inputs；返回定位片段后仍需读取正文。
read_file 增加 offset、next_offset 和文本位置，每段最多 16,000 字符，并控制 JSON 转义后长度，
避免大量引号、换行导致工具历史截断。分页避免拆开 Unicode 代理对。各段保存独立来源编号和位置。

深度研究的追问沿用原笔记，extend_research 可追加子问题，来源和原文摘录继续保留。
每次追问使旧复核失效；再次提交必须复核最新要求。自动保存新版 Markdown 与配对证据 JSON，
原报告不覆盖，研究详情列出旧版本。新主题或变更研究范围使用新会话。

报告正文及 Markdown 文件预览支持点击 [S编号] 查看本机保存的正文、原文摘录、读取时间和位置；
直接匹配的摘录高亮。证据面板支持关键词过滤，查看引用不会导航正在使用的研究浏览器。
助手消息关联研究 ID，避免旧会话中不同研究同为 S1 的引用被错误链接。仅资料研究显示资料检索次数。

核心检查增加到 141 项，覆盖长文末尾查找、搜索翻页、特殊字符、禁用网页、资料来源校验、
原证据保留、新问题覆盖、报告版本配对和追问导致复核失效；安卓设备另测引用点击回调。
版本码递增为 5，最低系统要求及内置官方 CLI 不变；最终构建与模拟器/真实模型验证见
`androidapp/dist/verification.json`。未改动桌面启动脚本或凭据。

0.4.0 真实模型验收：gpt-6-astra/xhigh 首次 7 轮完成长资料研究，再 6 轮阅读新导入补充文件并深化，最终 6 个子问题、6 段正文、10 条证据。资料检索命中 24,000 字符以后，全文有效条款被核对；新版报告 4,433 字符，原研究 ID、来源、摘录及旧报告均保留，未调用网页，无工具失败和 null。该用例在最后四项边界加固前运行，具体构建阶段已在 verification 记录，未把它表述为最终二进制的完整模型重跑。
最终通用包再次通过设备回归，安装哈希与 dist 一致，引用弹窗、证据筛选和原文高亮经截图验收，无运行时崩溃。两种最终 APK 同代码、同旧签名，官方 CLI 哈希及密钥排除检查通过。真机、旧系统和 x86_64 运行仍未验证。

### Android 0.3.0：补齐专用深度研究流程

用户反馈 CLI 和工具已正常返回，但仍像普通对话，与桌面 FA 调研不同。对比桌面研究提示、
规划检查、证据记录和 finalize_answer 机制，确认安卓版 0.2.0 只有 16 轮通用工具循环，
任何纯文字回答都会结束；此前连接与工具测试不足以证明具备深度研究能力。

新增普通对话、联网问答、深度研究三种模式，默认使用深度研究。手机端持久化研究子问题、
实际读取的来源、原文证据、搜索记录和复核结果；研究工具贯穿拆解、检索、阅读、记录、
复核、提交报告。深度研究每次最多 40 轮，普通文字不会直接结束；连续三轮不使用工具则明确暂停。
完成报告前检查多角度搜索、跨站正文证据、子问题覆盖、最新复核和有效来源引用。摘录必须
能在实际读取的原文中找到；来源不足允许受限报告，轮数用尽或取消只保存状态，不假称完成。
不同站点并不证明证据独立，相关性、独立性、冲突和推断仍由模型评估，流程检查不保证事实正确。

报告和证据 JSON 自动保存，可在文件页完整预览与导出。进度卡展示问题、检索、正文和证据
数量，详情可查看摘录、来源及复核。研究状态每步落盘，停止后可在原会话继续。
网页改变后重新读取会使用新来源编号以保留旧摘录；导出中途失败后，修订内容使用新的配对文件，
避免交付旧报告与新证据。来源编号放在工具内容前部，避免长结果截断后丢失编号。
Bing 结果优先读取标题链接并还原跳转地址；正文优先选主内容区域。
真实研究中还发现 WebView 上一页的延迟完成回调可能命中新请求，导致读取到上一页内容。
现在等待目标页面开始加载，并核对当前导航、完成地址与提取内容地址一致；增加连续切换网页的设备回归。
两次真实研究均因长文截断而保留核实缺口，据此加入 web_open 的 offset 分段续读与 next_offset
提示；相同 URL 的不同正文片段可分别读取和记录原文证据，不再只能取开头 16,000 字符。

实际取消、恢复测试还暴露出快速任务结束与前台服务通知启动之间的竞态，会触发安卓的
ForegroundServiceDidNotStartInTimeException。任务现在等通知进入前台后才执行，服务复用时
每次启动重新确认前台状态；停止服务与释放任务状态保持同一临界区，避免误停下一次任务。

核心回归增加至 101 项，覆盖普通文字提前结束、虚构摘录/来源/链接、未覆盖子问题、失效复核、
重复查询、研究恢复、受限报告以及部分导出重试。普通 API 与本机 Codex CLI 共用研究引擎。
APK 版本码递增至 4，仍使用原开发签名；ARM64 与通用包功能一致。真实模型及最终设备验收
的具体结果记录在 `androidapp/dist/verification.json`。

最终通用 APK 在 Android 15 ARM64 模拟器内通过自然问题实测：当前 `gpt-6-astra` / `xhigh`
由内置 CLI 调用，经与界面相同的 AgentApp 入口，7 轮自主完成 3 个子问题、2 次检索、
4 段来源正文与 9 条证据；主动以 offset 16000 续读 RFC，核对到此前缺失的章节，review=ready，
phase=complete。保存 3,374 字符中文报告及配对证据文件，来源、Markdown 表格、事实与建议、
独立性说明和局限齐备，无 null 气泡。前两次分别生成了明确标注局限的报告，保留在测试记录中。
最终设备还通过连续网页跳转、长文续读、取消、会话加载及继续研究测试。
两种 APK 的 classes.dex 完全相同，官方 CLI 哈希、同签名和密钥排除检查通过。

这是手机端单代理研究实现，尚未移植桌面多代理协作、Python 计算、ego-browser 或 PDF/Office。
没有改动 run.sh、run-codex.sh 或桌面凭据。

### Android 0.2.0：内置官方 Codex CLI，当前模型真实验收

按用户要求参考 `OpenMinis/MinisSkills/codex-on-ish`，只借鉴手机本地运行官方二进制的方式，
未执行其 iOS 安装脚本，也未采用 MITM 证书、伪造版本和模型目录改写。
内置未修改的官方 Codex CLI 0.172.0 Linux musl ARM64 / x86_64 文件，打包为安装器提取的
`libcodex.so`，由安卓应用 UID 执行。下载器支持分块续传，锁定官方 NPM 包 SHA-512；
构建再次校验执行文件 SHA-256。APK 附官方许可证和 NOTICE。

设置增加普通 API / 本机 Codex CLI，以及 CLI 推理强度。CLI 调用配置的 Responses 服务商，
结构化输出转成 FA 工具请求，搜索、阅读和文件工具由手机执行。密钥仍使用 Keystore 加密，
只在子进程环境中传入；每次临时 CLI 配置目录在调用结束后删除。

实际安卓测试发现并修复两类兼容问题：Android JSONObject.quote 把斜杠转义成 TOML
不接受的形式；官方结果文件路径检查不接受当前安卓目录布局。前者使用兼容 TOML 的
字符串转义，后者直接读取官方 JSONL 完成事件。Linux musl 的 DNS 路径在安卓不可用，
添加仅绑定回环、随机认证、只允许配置服务商的 CONNECT 隧道，由安卓负责 DNS / TCP。
CLI 仍验证端到端 TLS，隧道不解密或改写 HTTP。已测未认证、越界主机拒绝、字节透传和关闭。

用户明确要求使用当前模型测试：桌面官方 CLI 0.172.0 调用 `gpt-6-astra` / `xhigh`，
23.46 秒返回“FA Codex CLI 测试通过”。随后在 Android 15 ARM64 模拟器应用 UID 10207
内完成真实回答，并连续调用 read_file、web_search、web_open、write_file，读取随机校验码、
真实 Bing 搜索、打开 IANA Example Domains、生成包含校验码及来源的 Markdown，最终回复。
最终通用包再次完整通过同一测试，未出现 null 气泡或 AndroidRuntime 崩溃。
真实密钥由 adb 转发回环通道临时注入测试进程内存，未保存到模拟器连接设置或 APK；
测试检查了调用目录清理，打包后检查了密钥和桌面配置未泄入产物。

63 项核心检查通过；原生组件回归和格式截图检查通过。0.2.0 使用同一开发签名、版本码 3，
成功覆盖旧包。最低安装版本仍为 Android 8.0，但现需要支持 64 位的系统；x86_64 已校验并打包，
尚未运行验收。物理手机、Android 8–14 和 Gradle 路径仍未验收。
未改动 run.sh、run-codex.sh 或桌面模型凭据。

### Android 0.1.1：修复工具过程 null 气泡与回答排版

用户在模拟器反馈：第三方模型连接测试正常，最终能返回总结，但联网查询等中间过程全部显示
`null`，回答也没有格式。用同一工具回复 fixture 在桌面与 Android 15 上运行回归测试，桌面通过，
旧 APK 在 Android 端失败：`Tool-only content leaked into chat: [null, 找到来源，已完成总结。]`。
根因是 Android 自带 `org.json` 的 `optString` 将 `JSONObject.NULL` 转成字符串 `"null"`，
与此前桌面测试依赖的行为不同。旧版实际组件测试没有覆盖模型到工具的这段解析。

模型正文现在显式识别 JSON 空值，工具调用照常执行；空正文且无工具时返回明确错误。
兼容文本内容块，保持后续工具回合需要的服务商 reasoning 字段；不在界面展示推理原文。
加载旧会话时，仅清理与历史工具调用对应的错误 null 气泡，保留用户输入和合法字面量回答。
工具成功与失败均记录，可展开查看网页来源、摘要或失败原因；WebView 的 HTTP、DNS、超时
等故障有明确提示。新增原生 Markdown 渲染：标题、粗体、列表、引用、表格、代码块、HTTP(S)
链接及复制原文。没有引入可执行模型 HTML 的 WebView 渲染。

产物 `androidapp/dist/FrontierAgent-android-0.1.1.apk` 使用原开发签名，版本码升为 2，
在专用模拟器上成功覆盖安装 0.1.0 并恢复会话。50 项核心检查通过，20 项响应回归检查在
Android 原生 JSON 环境再次通过；工具循环实际调用 Bing 搜索并读取 IANA 官方网页，
验证结果回传、可展开来源和 Markdown 界面，未出现 null 气泡或 AndroidRuntime 崩溃。
模型响应使用固定 fixture，未验证用户的第三方服务。没有改动桌面启动脚本和凭据。

## 2026-11-28

### 安卓独立运行首版 APK

用户选择「手机独立运行，电脑关机后也能使用」，新增独立的 `androidapp/` 原生 Java 工程。
产物为 `androidapp/dist/FrontierAgent-android-0.1.0.apk`，Android 8.0 起可安装，面向
Android 15 构建；采用本地开发签名，未发布到应用商店。桌面启动入口与 `.env` 不变。

手机直接调用用户配置的 HTTPS Chat Completions 接口，API Key 通过 Android Keystore
加密保存；APK 不包含桌面凭据。安卓实现自己的单代理工具循环：搜索、网页读取、
工作区文件列表/读取/新建、工作计划；最多 16 轮，用户可停止。界面包括对话、浏览、
文件、历史及模型连接测试。文本导入导出使用系统文件选择器，任务通过前台服务展示通知，
会话及中断标记保存在应用目录。

这是 FA 工作方式的轻量安卓移植，**不包含完整 Python 运行时、多代理、命令执行或 Office/PDF**。
桌面 Codex CLI 登录和 ego-browser 不能在该 APK 中使用；模型需要允许普通 API 直连，
浏览器改为手机 WebView。手机独立运行不等于离线推理，模型和检索仍需要网络。

本机原先没有 JDK/Android SDK。将 JDK 17、SDK 35 和专用 arm64 模拟器安装到
`.apodex/android-build/`；Gradle 分发下载失败，因此使用已安装的官方
`aapt2 → javac → d8 → zipalign → apksigner` 构建并验证 APK，提供可重复构建脚本。
标准 Gradle 工程同时保留，但本轮未验证该构建路径。开发签名密钥也只保存在该本地目录。

验证：30 项核心检查通过；Android 15 模拟器成功安装并启动，界面截图已检查，
独立测试 APK 验证实际 Android Keystore 加密往返、本地文件读写、WebView 读取真实
IANA 网页的标题和正文。未复制个人 API 密钥到模拟器，模型多轮协作使用确定性模拟模型验收；
真实模型接口需要用户安装后配置测试，真实手机兼容性尚未验证。构建和测试记录保存在
`.apodex/android-build/`，安装及能力说明见 `androidapp/README.md`。

### 本机资料检索优先使用 ego-browser

新增 `ego_browser` 工具，调用本机官方 CLI 的 `skill` / `nodejs` 入口。交互式原生
`react` 和 `agent_team` 默认启用，团队协调器将浏览器任务交给单一研究代理。
共享检索指引明确 ego-browser 优先、`web_search` / `web_fetch` 备用，并覆盖先前
ReAct 中 Fathom 优先的提示。模型工具仍由 FA 执行，包括 `codex_cli` 模型调用。

- 使用安装版本动态提供的说明，按 10,000 字符分页；ReAct 和团队结果处理器保留分页提示
  与结束标记，避免默认 6K/15K 输出截断丢失后半份使用规则。
- 原生启动改写 HOME 前记录桌面用户目录，因此 GUI、普通入口和 Codex 入口均能找到
  用户安装的浏览器。子进程只携带必要环境变量，脚本通过 stdin 传递，不带模型密钥。
- 浏览器脚本保留普通执行审批和计划模式限制；不将任意脚本标记为只读。进程内串行执行，
  超时或取消清理 CLI 子进程，并提示浏览器端操作可能仍有影响，应检查同一 TaskSpace。
- 容器、bwrap、非原生环境拒绝调用；`REACT_NO_WEB` / `SWARM_NO_WEB` 的工具过滤覆盖
  新入口。基准配置不自动添加浏览器，显式自定义工具列表保持收窄。
- 默认 `FRONTIER_AGENT_BROWSER=ego`；`builtin` 恢复原检索偏好；可设置
  `FRONTIER_AGENT_EGO_BROWSER_BIN` 覆盖程序路径。使用说明已补入中文 TUI 教程和 `.env.example`。

`run.sh`、`run-codex.sh` 和 `.env` 均未修改；`.env` 与接入 Codex 前的原始备份仍逐字节一致。
已通过 FA 工具在原生 HOME 环境下实际打开并读取网页。随后用真实 `run-codex.sh`
完成完整 ReAct 验收：`gpt-6-astra` 在 11 回合内分三次读完说明、打开 IANA
Example Domains 页面、回传标题和用途，并用独立脚本结束原 TaskSpace；全程未使用
备用模型、`web_search`、`web_fetch` 或 `bash`。记录和断言摘要位于 `.apodex/ego-smoke/`。
团队模式已验证配置和指引接线，未另行执行真实多代理模型任务。相关回归测试 217 项通过，
Ruff 通过，全项目 Pyright 无错误或警告，两个入口及共享启动脚本的语法检查通过。

### 分离 Codex 启动入口，恢复原有默认模型

按用户要求新增可执行的 `run-codex.sh`，仅在本次启动的子进程环境中选择
`codex_cli` / `gpt-6-astra` / `xhigh`，继续复用本机 Codex 认证。
支持原有的模式、工作目录、恢复会话及单次任务参数；使用
`FRONTIER_AGENT_CODEX_MODEL` / `FRONTIER_AGENT_CODEX_EFFORT` 可覆盖默认模型和推理强度。

`run.sh` 文件本身未改动；恢复 `scripts/run-macos.sh` 原有的配置检查，并确认 `.env`
没有后续人工修改后，从接入前备份完整恢复。因此 `./run.sh` 再次默认使用
`apodex/apodex-1.1-mini:free`，Codex 专用启动命令改为 `./run-codex.sh`。
macOS 应用的 `Repository default (.env)` 也随之恢复原有默认配置。
分离前配置另存于 `.apodex/config-backups/codex-entrypoint-split-20261128/`。

验证：两个入口的启动参数转发、包含空格的工作目录、会话恢复参数及 Codex 临时环境覆盖
均通过本地检查；确认启动不会改写 `.env`。原配置与接入前备份逐字节一致，`run.sh`
与分离前版本一致。两项启动检查测试、Ruff 与三个启动脚本的语法检查通过。

### 通过官方 Codex CLI 接入当前模型

本机 Codex 配置选择 `gpt-6-astra` / `xhigh`。网关允许查询模型列表，但拒绝 FA
直接调用 Responses API，返回「仅允许官方 Codex 客户端」。新增 `codex_cli` 传输，
使用已安装的官方 `codex exec`，沿用其配置与认证，没有复制令牌或伪造客户端。

- FA 将对话和工具定义交给 Codex，接收结构化回答与函数请求；工具由 FA 原有执行器和权限层执行。
  Codex 子进程使用临时工作目录，关闭自身命令工具、MCP、插件、Hooks、网页工具与通知。
- CLI 返回完整回合后转为 FA 的文本与工具事件，保留用量；等待时发送活动信号。
  同一 FA 进程内的请求串行处理，取消和超时会终止子进程组并清理临时文件。
- 原生运行时改写工具 HOME 前保存 Codex 配置位置；支持 `FRONTIER_AGENT_CODEX_HOME`
  与 `FRONTIER_AGENT_CODEX_BIN`，macOS 图形界面也能查找 Homebrew 安装。
- `react`、`agent_team`、会话摘要及报告支持此传输。模型选择、启动参数、会话恢复和
  工作流缓存同步协议及推理强度；切换失败恢复原客户端。编号模型支持独立协议及推理强度。
- `.env` 默认改为当前模型，原 OpenRouter 默认模型保存在第 6 个选项；其余提供方、备用模型、
  搜索及视觉设置保留。配置备份位于 `.apodex/config-backups/codex-integration-20261128/`，
  凭据文件权限维持 `600`。`run.sh` 启动检查支持 CLI 认证，不再要求该模式填写 API 密钥和 URL。

**真实验证**：普通调用返回预期标记；通过完整 FA 原生 ReAct 流程执行 `read_file`，
准确回传临时文件中的随机内容（4 回合、3 次 FA 工具调用）。随后使用真实 `./run.sh`
和更新后的默认配置再次得到预期回复。以上验收关闭备用模型，确认由 `gpt-6-astra` 完成。
`react` 与 `agent_team` 的本机配置检查均通过；团队模式未另做真实多代理任务验收。

**回归验证**：在不含本机 `.env` 的临时副本中，255 项相关测试通过，覆盖子进程取消与超时、
请求串行、工具事件组装、模型切换与恢复、主/报告客户端、原生启动、环境加载和应用通信桥接。
Ruff 通过；全项目 Pyright 为 0 errors / 0 warnings；启动脚本语法检查通过。
本轮未重跑全部 Python 测试。真实验收记录保存在 `.apodex/codex-smoke/`。

**使用（已按后续要求调整）**：Codex 入口为 `./run-codex.sh`；`./run.sh` 和 macOS 应用
`Repository default (.env)` 使用恢复后的原有默认模型，见上方「分离 Codex 启动入口」。

**边界**：此传输依赖本机已配置好的官方 CLI，按完整回合显示回答；CLI 未提供硬性输出 token
上限，FA 的 `max_tokens` 在此作为回答预算和上下文预留。支持内嵌 PNG/JPEG/WebP 图片，
远程图片 URL 明确报错。CLI 错误只返回不含凭据的诊断，连接配置仍在 Codex 中维护。

## 2026-11-26

### 合入上游修复并接通原生客户端模型设置

**上游修复**：筛选合入权限文件读取与原子保存（PR #72）、团队工具输出截断
（PR #66）、下载响应文件名解析（PR #65）。权限文件损坏或不可读时阻止工具执行，
避免丢失已保存的拒绝规则；团队模式的命令输出预算跟随配置，保留恢复路径与执行结果；
下载文件名使用标准头部解析，支持引号、分号、编码文件名及 `filename*` 优先级。

**原生客户端与运行时**：

- macOS 只提供运行时支持的 `react` / `agent_team` 模式，旧模式偏好迁移到 `react`。
- 选中模型的上下文窗口和显式输出上限随启动参数传入 Python；未填输出上限继续继承配置，
  无效组合在启动检查中提示具体设置项。
- 主工作流、会话摘要和团队报告共同遵循 `OPENAI_PROTOCOL`；原生 Anthropic / Responses
  保留推理内容块，Responses 不再带入 Chat Completions 的默认采样参数，输出上限转为整数。
- 输入预算按「上下文窗口 − 输出上限」计算，保留更小的显式输入限制；推理防失控阈值随输出上限调整。
- 备用模型使用独立的 `OPENAI_FALLBACK_PROTOCOL`。协议、预算或备用模型设置变化会刷新工作流客户端缓存。
- 仅调整交互式 `tui` 配置；基准配置及调用方完整内联配置维持原有语义。

**版本与本地配置**：继续锁定 `apodex-agent-core==0.14.1`，本轮不升级核心库；
本机 `.env` 未修改。测试使用合成凭据和本地模拟服务，没有调用真实模型。

**验证**：新增 53 项配置及缓存回归测试通过；相关修复套件此前 292 项通过。
Ruff（项目 CI 范围及本轮测试）通过；Pyright 为 0 errors / 0 warnings。
macOS 应用本体编译通过，97 项单元测试及 3 项真实子进程启动、通信、退出测试通过；实时模型用例未启用。

完整 Python 测试在不含 `.env` 和会话数据的临时副本中运行：**4936 passed / 8 skipped / 1 failed**。
唯一失败是 `test_redirect_hops_are_validated_not_followed_blindly`：本机代理把 `www.iana.org`
解析为 `198.18.0.14`，被公网地址检查拒绝，与既有开发日志中的 fake-IP 环境问题一致。
跳过项为 macOS 不具备的 Linux 路径 / bubblewrap 以及未发现 poppler 的扫描 PDF 用例。
复测使用项目 `.venv/bin` 优先的 PATH 和短临时路径 `--basetemp=/private/tmp/fa-final-tests`，
解决系统旧版 Python 和 uv 长路径启动包装器引发的测试环境失败。临时副本允许测试加载自己的
合成 `.env`；直接在工作区跑定向测试时使用 `PYTHON_DOTENV_DISABLED=1`。

## 2026-10-08

### 合并上游 main（52 个提交：agent-core 0.12.2 → 0.14.1）

**背景**：上游落后 52 个提交，核心是 bash-policy/路径门/沙箱的**安全加固**（shell 深嵌套绕过组拒绝、
bwrap 测试假通过、可写挂载被当系统路径、路径门 bypass、spill 恢复等 7 个修复 PR）。

**过程**：

1. 先把本会话全部成果提交为本地提交（`5f61a28`）；
2. `merge-tree` 预演 → 实际冲突仅 2 个：`apodex/README.md`（env 示例段落，两侧合并）与 `uv.lock`
   （取上游后 `uv lock` 重新解析，164 包）；
3. 上游"删除"的 `apodex/bridge/`、`macapp/`、`DEVLOG.md`、`run.sh` 实为本地独有文件（上游从未有过，
   D 记录只是 diff 方向视图），合并实测全部幸存；
4. 合并后修一处测试桩：上游新增的 checkpoint 并发测试用 `__new__` 构造最小会话，
   缺本地新增的 `model_label` 字段 → `_persist` 静默吞 AttributeError → 补上字段即过。

**验证**：`uv sync` 升级 agent-core 0.14.1 后全量 **3639 passed / 6 skipped**
（含上游新增的 bash-policy/path-gate/parallel-search 安全测试套件；
`test_global_install` 7 项 error 仍为本机 uv tool 布局预存在问题）。
端到端：无头任务（answer=42 ✓）、`/model` 多 provider 列表（用户 .env 已扩到 5 个槽位 8 个模型）、
fallback 双腿、SVG 提示语全部正常。

**注意**：上游 0.14.1 的 compaction 语义有变（首条用户消息逐字保留、Any 参数生成 string schema），
基准对比时留意。tiktoken 缓存警告（cl100k_base 缺失）可用
`python -c 'import tiktoken; tiktoken.get_encoding("cl100k_base")'` 预热。

## 2026-10-07

### 画图默认 SVG（`FRONTIER_AGENT_FIGURE_FORMAT`）

**需求**：agent 画图默认输出 SVG（矢量），而不是 PNG。

**实现**：图表由模型自己写 matplotlib/plotly 代码生成（没有绘图工具，两个工作流也没有
SkillInjectionMiddleware），所以格式只能是**提示语指令**——落在已有的 `CHART_NOTE`
（matplotlib 裁剪规则）旁边，由环境变量驱动：

- `workflows/stateful_react_agent/_runtime.py`：新增 `FIGURE_FORMAT_ENV` /
  `figure_format_note()`，`render_system_prompt_notes()` 在 `CHART_NOTE` 后追加；
- `workflows/agent_team/prompts.py`：同款副本，主 agent 与子 agent 两处 `CHART_NOTE`
  追加点都接上（都在稳定前缀段，缓存层级不变）；
- `apodex/userenv.py`：加入 `FORWARDED_RUNTIME_VARS`（docker 转发）；
- `.env`：本机已启用 `FRONTIER_AGENT_FIGURE_FORMAT=svg`；`.env.example` / README 记录。

指令内容：默认 `.svg`，matplotlib 无需额外依赖、plotly 需 kaleido、照片/截图仍用光栅、
文件名与引用路径按 `.svg` 写；任务明确要求其他格式时以任务为准。未设置或非 `svg` 值 = 原样（PNG）。

**验证**：`tests/test_stateful_workflow.py::test_figure_format_note_follows_the_environment`
（默认无注记 / 设 `svg` 后两个工作流都出现，且大小写不敏感）；真实网关对照实验（服务商 B `glm-5.3-flash`，同一提问）：

| `FRONTIER_AGENT_FIGURE_FORMAT` | 提示语含指令 | 模型输出 |
|---|---|---|
| `svg` | 是 | `fig.savefig('/outputs/figure.svg', bbox_inches='tight')` |
| 未设置 | 否 | `fig.savefig('/outputs/final_chart.png', dpi=300, bbox_inches='tight')` |

**取舍**：这是提示语层面的默认，不是工具层强制——基准评测（benchmark profile）若要求 PNG，
任务描述会覆盖；跑评测时把该变量清空即可回到纯 PNG。

### 读图/扫描件："vision unavailable" 的根因与修复

**症状**：`read_file` 对图片回 "note: image — vision unavailable (set READDOC_VISION_URL/MODEL/KEY); not read."，
但 vision 明明配了（provider-a.example + glm-5.3-flash）。

**根因**（两条，独立）：

1. **provider-a.example 不透传图片输入** —— 实测该网关对任何模型带图请求一律 400
   （"Please check your request parameters"，换 http 图片 URL 同样 400）；纯文本 200。
   `glm-5.3-flash` 本身能读图：同一 payload 在 provider-b.example 上正确读出图中数字
   （kimi-k3 / minimax-m3 / deepseek-v4.1-flash 也可；服务商 B 的 `glm-5.3` 是纯文本路由，404 无图像端点）。
   `_vision_read` 拿 400 → 返回 None → 工具打出那句固定提示（提示语只管"没读到"，不管原因）。
2. **扫描 PDF 只有 OCR 一条路** —— `_deep_page` 在 `route == "ocr"` 时只调 `_ocr_page`；
   `READDOC_OCR_URL` 未配置就只留 "routed to OCR (set READDOC_OCR_URL) + 文本层兜底"，
   即使 vision 配好了也不会去渲染读图。

**改动**：

1. `.env`：`READDOC_VISION_URL` 改指 `https://provider-b.example/v1`，`READDOC_VISION_KEY=${OPENAI_API_KEY_3}`
   （hub 那条保留在 OPENAI_*_2；备用服务商返回 402，暂不可作视觉腿）。
2. `plugins/tools/_reader_pdf.py`：新增 `_vision_page()`（渲染单页 → `_vision_read`），
   `_deep_page` 的 ocr 分支在 OCR 未配置**或失败**时改走 vision 兜底（标签 `| vision (no OCR port)` /
   `| vision (OCR failed)`），两者都没有才保留原提示；OCR 成功后的图注路径同样复用该助手。
   文件头协议说明同步更新。
3. 提示语区分两种失败：`_reader_core.py` 与 `apodex/local_tools.py` 的图片分支在
   `READDOC_VISION_URL` 已设置时改说"请求失败（端点/模型拒绝或超时，READDOC_TRACE=1 看错误）"，
   不再把用户指向已经配好的变量。
4. `.env.example` / `.env` 注明：OCR 留空即可，扫描页由 vision 读；只有自建 `POST /ocr` 服务时才需要填。

**验证**：

- 实机：真实网关（服务商 B）下渲染一张无文本层的扫描页 PDF → 读取出 "SCANNED INVOICE / Total: 42.7M USD"，
  标签 `| vision (no OCR port)`，旧 "routed to OCR" 提示消失；`_vision_read` 直接调用同样成功。
- 新增 `tests/test_document_bundles.py::test_scanned_pdf_falls_back_to_vision_when_no_ocr_port`
  （本地 mock 视觉服务，离线可跑；同时钉住"两者都未配置才回旧提示"）。

### 环境备注

`tests/test_network_tools.py::test_redirect_hops_are_validated_not_followed_blindly` 在本机失败：
`www.iana.org` 被本机 DNS 解析到 `198.18.0.45`（fake-IP 代理），测试要求真实公网地址 —— 环境问题，非代码缺陷。

### vision 换端点的排查：两个真 bug + 一次失败的迁移

**背景**：用户要求把 vision（`READDOC_VISION_*`）切到新网关 服务商 C 的 `gemini-3.7-flash`。实测后**没有切**
（该模型在这条网关不收图片），并在排查中修掉两个真 bug、把 vision 维持在实测可靠的端点。

**实测结论（同一张图，真实 `_vision_read` 调用）**：

| 端点/模型 | 结果 |
|---|---|
| 服务商 C `gemini-3.7-flash` | HTTP 200 但 `content:null`、`completion_tokens:0`、`prompt_tokens:16` —— **图片根本没进模型**，纯文本正常 → 不可用 |
| 服务商 C `kimi-k3`（默认带 `chat_template_kwargs`） | 一次 55.8s 输出退化乱码、一次 133.7s `IncompleteRead` |
| 服务商 C `kimi-k3` + `READDOC_VISION_THINK=1` | 旧代码复测 **1/3**（一次 12.3s 空响应、一次 121.1s 失败）；加空正文重试后 **3/3**（4.6–7.2s） |
| 服务商 B `glm-5.3-flash` | 当天 5 次读图全部成功（3–12s，含多行文字与扫描页）→ 维持 |

**修掉的两个 bug**（与端点无关，任何网关都受益）：

1. **vision 请求被 Cloudflare 按 UA 拦截**：`_vision_read` 走 `urllib`，默认 UA `Python-urllib/3.12` 在
   服务商 C 这类网关直接 403 `error code: 1010`（看起来像"vision 挂了"，实际只是头没带对）。
   现按 LLM 客户端的同一约定加 `User-Agent`（`FRONTIER_AGENT_LLM_USER_AGENT` 覆盖，默认
   `frontier-agent/1.0`）。
2. **HTTP 200 + 空正文被当成"没有答案"就放弃**：读取器原来只在抛异常时换 payload 重试；
   现在"空正文"也算软失败，按 变体顺序（thinking-off → 纯 body ×2，`READDOC_VISION_THINK=1` 跳过第一个）
   继续尝试，并在 trace 里记录 attempt/error。

**改动**：`plugins/tools/_reader_core.py`（`_vision_headers()` + 重试循环重写）；
`.env` 维持 服务商 B glm-5.3-flash 并注明两种替代方案的实测结论；`.env.example` 补充
`READDOC_VISION_THINK` 与网关兼容性说明。

**验证**：`tests/test_document_bundles.py` 新增两例（UA 头 + 空正文重试，本地 mock，离线可跑）；
回退后真实配置读图 ✓（6.4s）；全量回归见下。

**取舍**：服务商 C 的图像通道不稳（1/3），所以不拿日常任务冒险；若想用它作主、服务商 B 兜底，
需要给 vision 加一条 fallback 链（与 `llm.fallback` 同思路），本次未做。

**UA 拦截的收口**（用户追问"如何解决"）：Cloudflare 的 1010 只拦**库默认 UA**
（`Python-urllib/3.x`；实测 httpx 的默认 UA 两个网关都放行）。审计全仓出站调用：`web_fetch` /
`_download_runner` / 学术抓取 / LLM 客户端本就自带 UA；漏的是 vision（已修）、**OCR 端口**、
`view_image`、`summary_llm` —— 后三处一并补齐，统一走
`frontier_agent.infra.config.gateway_user_agent()`（env 覆盖 → 默认 `frontier-agent/1.0`；
reader 片段因自包含复刻同样两行）。验证：reader 的 UA 断言在 wire 级 mock 测试里；
`view_image` 与 `summary_llm` 用本地 mock 往返确认新头落线且返回值正常。

---

## 2026-10-06

### 524 中途断线：react 工作流补上 `llm.fallback` 故障转移

**症状**：运行到一半报 `LLM call failed — Provider/model: openai/glm-5.3 · Reason: exhausted · Error code: 524`，
只剩部分输出（"…标记 t2 已完成，并开始撰写报告"）。日志（`.apodex/runs/20261006-082707+0800-react-0c50/engine.log`）显示：
网关 provider-b.example 连续 524 → 该轮 5 次重试全打在同一端点 → `llm_error` 收尾；
连 `force_final_answer` 的 2 次救援调用也是 524，直接放弃。

**根因**：`create_swarm_llm`（agent_team）支持 `llm.fallback:` 故障转移链，
但 `create_react_llm`（react，run.sh 默认模式）**没有** —— 单客户端，重试永远打同一个死端点。

**改动**：

1. `workflows/stateful_react_agent/profile.py`：拆出 `_build_react_leg`（协议分发 + OpenAIClient 构建），
   `create_react_llm` 在 `llm.fallback.model` 非空时包一层 `LLMFallbackChain`，
   触发条件与 agent_team 一致 `("rate_limit", "5xx", "timeout")` —— Cloudflare 524 属 5xx。
   循环自身的重试、流式看门狗与 `force_final_answer` 共用这个 client，救援调用同样会转移。
2. 两个 TUI profile（react / agent_team 的 `profiles/tui.yaml`）加环境驱动的 `fallback:` 段：
   `OPENAI_FALLBACK_MODEL / _BASE_URL / _API_KEY`（model 为空即关闭；key 省略回落 `OPENAI_API_KEY`）。
   `.env` 支持 `${...}` 插值，所以 `OPENAI_FALLBACK_API_KEY=${OPENAI_API_KEY_2}` 可直接复用槽位密钥。
3. `.env` / `.env.example` / README 说明；本机 `.env` 已启用（指向 provider-a.example 的 glm-5.3-flash）。

**验证**：

- 真实 HTTP 栈冒烟：本地 mock 主腿回 524、备腿回正常补全 → `chat` 返回备腿内容，
  `response_metadata.fallback_used == 1`；真实 `.env` 渲染出 2 条腿（当前模型 → hub）。
- 新增 `tests/test_stateful_workflow.py` 两例：profile 渲染/接线、524 转移行为（假客户端记录两侧 URL）。
- **provider-a.example 实机验证**（真实调用 `glm-5.3-flash`）：HTTP 200（约 5–7s）、流式可用（首块 6.2s、155 deltas）、
  工具调用可用（`finish_reason=tool_calls`、参数 JSON 完整），经 `create_react_llm` 客户端栈验证 —— 备腿可承接 react 循环。
- `apodex/tests` 全量 + `tests/` 中引用节点模块的 5 个文件 **998 passed**；
  `test_global_install.py` 7 项失败仍是本机 uv 布局预存在问题（stash 基线同样失败）。

**取舍**：故障转移是固定第二腿，不随 `/model` 切换变化（切换只改主腿）；
原生 Anthropic 协议腿同样可作备腿（每腿独立走协议分发）。报告 LLM（agent_team 的 `report_llm`）
未接转移 —— reporter 默认关闭，后续需要再补。

---

## 2026-10-05

### 多 provider 运行时切换（`OPENAI_MODELS` + `/model`）

**需求**：`.env` 配置多个模型（含不同 provider），`run.sh` 起的会话里用 `/model` 切换，
react / agent_team 工作流真实生效 —— 切模型、切 base_url、切 key 一起。

**根因**（切换原本只到 session 层，工作流静默沿用启动模型）：

- 两个工作流的 LLM 在**每个任务开始时**从 `workflows/*/profiles/tui.yaml` 渲染，模型/端点来自环境
  `${OPENAI_MODEL}` / `${OPENAI_BASE_URL}` / `${OPENAI_API_KEY}` —— `publish_model_overrides` 的
  docstring 已经记录了这条链路（`--model` 必须写回 `os.environ` 才生效就是这个原因）。
- 而 session 的 `/model` 只改 `self.cfg` 并重建 `self.llm`（压缩 / 最终渲染用），**不写环境变量**；`/mode` 同理。
- 工作流节点把建好的 client 按 profile 名缓存在 `_llm_cache`，键里没有模型 —— 即使环境变了也命中旧条目。
- 配置文件里没有"一条选择 = 一个端点"的概念：`llm.models` 只是裸模型名，选择器无从携带 base_url/key。

**改动**：

1. `.env` 三种写法（同一套 `ModelChoice` 机制）：
   - **编号槽位（主推）**：`OPENAI_MODEL_2` / `OPENAI_BASE_URL_2` / `OPENAI_API_KEY_2`（可选
     `OPENAI_PROVIDER_2`）—— 一个端点就是一个三行组，编号递增；URL/key 缺省沿用 `OPENAI_*`。
     槽位模型值支持逗号分隔（`OPENAI_MODEL_2=a,b,c`）：同一 provider 多个模型，URL/key 只写一次。
     全在 .env 里，不碰 providers.yaml。编号扫描用 `^OPENAI_MODEL_(\d+)$` 正则，按编号排序。
   - `OPENAI_MODELS`（逗号分隔）：裸 `model-id` 同端点；`provider:model`（如
     `deepseek:deepseek-chat`）解析 `config/providers.yaml` 注册表条目，凭据仍全来自 .env。
     provider 前缀只有命中注册表才按 provider 解释，所以含冒号的模型 id（Bedrock 版本号）仍是同端点条目。
2. `apodex/profiles`：新增 `ModelChoice`（name → model/base_url/api_key/provider + `switchable`/`reason`），
   `_model_choices` 解析注册表条目、`_env_slot_choices` 解析编号槽位，都在 profile 加载时合并
   （重名先定义者胜）；`_model_list` 对候选按逗号拆分（.env 是扁平文件）。
   原生 Anthropic/Bedrock 协议与缺 key 的条目标 `switchable=False` 并给出可操作原因，切换时拒绝而非静默用错端点。
3. `publish_model_overrides` 移到 `apodex/llm.py`（session 不能 import cli）并新增
   `endpoint=True`：同时发布 `OPENAI_BASE_URL` / `OPENAI_API_KEY` / `OPENAI_PROVIDER`。
   `/model <选择>` 换 `cfg` 四个字段并整组发布；`/model <裸 id>` 仍只换模型；`/mode` 采用新 profile
   的默认模型+端点并整组发布（此前 `/mode` 也不写环境）。
4. 两个工作流的 `_llm_cache` 键改为 `(profile 名, 模型相关环境指纹)`：切换后首个任务重建 client，
   环境不变时照旧复用；`report_llm` 与子代理同走环境，一并跟随。
5. 会话持久化 `model_label`（选择器条目名），`--resume` / `/sessions` 据此恢复该选项自己的端点；
   `--model` 同样接受这些名字，选到不可切换条目直接报错退出。TUI 选择器的 "current" 标记改用 label。
6. **展示格式**：`/model` 列表与 TUI 选择器把每个条目渲染为 `provider -> model`
   （label = 显式 provider 名，否则端点 host，如 `provider-a.example -> glm-5.3-flash`），一眼可确认切换目标；
   可输入名与模型 id 不同时（注册表条目 / 别名）行尾附 `[name]`。同名模型出现在两个端点时不再丢弃后一个，
   而是以 `model@host` 别名保留（如 `deepseek-v4-flash@provider-b.example`），真正相同的三元组才去重。
7. docker 转发：编号槽位无需进 `FORWARDED_RUNTIME_VARS` 枚举 —— `forwarded_names()` 本来就带上
   每个 env 文件里定义过的名字；`OPENAI_MODELS` 加进了该常量（它是 profile 插值的新名字）。

**验证**：

- 冒烟脚本：编号槽位（`OPENAI_MODEL_2/3`）无需注册表即出现在 `/model`，`/model 2` 后
  cfg/环境/工作流渲染三处一致，切回基础模型恢复基础端点；注册表 `provider:model` 走同一路径
  （临时双 provider 注册表冒烟），anthropic 条目被拒绝且状态不变；csv 逗号多模型、同名跨端点别名
  均按预期出现在列表并能切换（用真实 `.env` 复核）。
- 新增 `apodex/tests/test_model_switch.py`（编号槽位解析与会话切换 / 逗号多模型 / 同名跨端点别名 /
  列表与选择器展示格式 / 注册表条目解析 / CLI `--model` / resume 恢复端点 共 10 例；自带
  `isolated_openai_env` 环境隔离 —— 加载器会把开发者真实的 .env 槽位带进测试，profile 断言必须自己兜住）。
- `apodex/tests` 全量 + `tests/` 中引用节点模块的 5 个文件 **996 passed**
  （`test_global_install.py` 的 7 项失败是预存在的本机 uv tool 布局问题，stash 后基线同样失败）。

**取舍**：运行时切换支持 OpenAI 兼容 wire（openai / openai_compat 及任何兼容网关）；
原生 Anthropic Messages / Bedrock 协议需要会话客户端与工作流同时换协议，选择了显式拒绝并给出原因，
而不是假装切换成功。跨协议切换是后续功能。

---

## 2026-09-01

### 基线

ApodexAI/FrontierAgent 的本地 fork，v0.1.0 unreleased，main @ `2b82a43`。
约 14.6 万行 Python（3.12，uv 管理），加一个新增的 SwiftUI 客户端。

依赖方向单向且被 CI 强制：`core ← components ← workflows`，评测层消费框架、
框架永不 import 评测层（`tools/import_smoke.py --stage 1` 让 `benchmarks` 不可导入来验证）。

| 目录 | 规模 | 职责 |
|---|---|---|
| `frontier_agent/` | 135 文件 / 27k 行 | 框架内核：agent loop、工具抽象、LLM 适配、调度 |
| `apodex/` | 68 / 26.7k | 终端产品：CLI + Textual TUI、沙箱、权限 |
| `workflows/` | 51 / 14.3k | 两个原生工作流：ReAct 与 Agent Team |
| `plugins/tools/` | 57 / 23.8k | 工具实现：web、文件、bash、Office 文档 |
| `benchmarks/` | 145 / 39.5k | 评测：public runner、FrontierChallenge、FrontierSearchBench |
| `tests/` + `apodex/tests/` | 77 / 14.5k | 测试 |

运行现状：模型 `glm-5.2`（`.env` 的 `OPENAI_MODEL`），native runtime 非 Docker。
本机 macOS native 沙箱未启用 setuid，`Tool-user isolation inactive` —— 模型命令以 harness uid(501) 运行。
产物落在 `.apodex/runs/<timestamp>-<mode>-<id>/`（session.json / trace.jsonl / engine.log / trajectories / outputs），
注意这些文件不保证每次都完整落盘。

### 内核要点（阅读代码时值得先知道的）

`frontier_agent/core/runtime/loop/agent_loop.py::run_agent_loop` 是心脏。每轮四阶段
（准备请求 → 调 LLM → 解析响应 → 并行执行工具），任一阶段都能返回 `stop_reason` 提前跳出。

- **轮次预算与重试预算分开**：`max_attempts = max_turns + 200`。observer 触发的回滚通过
  `continue_to_next_turn` 把 `turn` 减回去，不消耗轮次额度。
- **Observer 驱动控制流**：`Intervention`（`stop_reason` / `inject_messages` / `pop_last_message` /
  `skip_tool_execution`）由 `merge_interventions` 合并，这是外部干预 loop 的唯一入口。
- **工具调用解析很宽容**：`MultiFormatToolCallParser` 除原生 function calling，还兜底
  `<tool_call>`、`<use_mcp_tool>`、截断输出里括号不配对的 JSON，甚至从 `<think>` 里捞回泄漏的调用。
- **并行执行但保序**：`tool_exec.py` 并行跑工具，结果写进预分配槽位 ——
  回给模型的顺序始终等于模型请求的顺序。
- **失控防护**：流式停顿看门狗 `LLMStreamStalled`；`_runaway.py` 检测「只有 reasoning 且撞上
  token 上限」的补全，降 `max_tokens` 重采样，且重采样用的临时引导不进入持久历史。

工具抽象在 `core/tool.py`：`@tool` 用 `get_type_hints` + `inspect.signature` 在**运行时**推断
JSON schema，鸭子类型识别 pydantic 模型，并把嵌套 `$defs` 提升到文档根（否则 `#/$defs/...` 引用悬空）。
**这就是 ruff 故意不启用 `TC` 规则的原因** —— 把类型 import 藏进 `TYPE_CHECKING` 会直接打断 schema 推断。
没有全局工具注册表，每次调用现场构建 `tool_map`，访问控制由 `ResourceManager` + `ToolPermissionContext` 做。

LLM 层：`infra/config.py` 选 provider（openai / anthropic / qwen / deepseek，后两者复用
`OpenAIClient` 换 base URL），线协议由 `protocol_client.py` 独立选择
（`chat_completions` / `anthropic` / `responses` / `bedrock`）。
`model_registry.yaml` 名字很大，实际只做一件事：把 model-id 正则映射到 `thinking_format`。

`plugins/tools/` 有个特殊模式：`_reader_*.py` / `_writer_*.py` **不是可导入模块，而是源码片段**。
`_doc_reader.py::reader_src()` 和 `_create_file.py::writer_src()` 把它们拼成完整脚本，
经 stdin 送进沙箱执行 —— 这是 pyproject 给这些文件开 `F821` 豁免的原因（共享辅助函数只在拼接后才解析得到）。
Office 依赖（openpyxl / python-docx / python-pptx）放进主 dependencies 而非 extras，
为的是让 `create_file` 在任何运行时都确定可用，不依赖会话内 pip install。

### 本地定制（未提交）

`git status`：11 文件 modified，`.workbuddy/` + `apodex/bridge/` + `apodex/tests/test_bridge.py` +
`macapp/` + `run.sh` / `start.sh` / `stop.sh` 未跟踪。

1. **移除 `web_search`**（无 Serper key，留着必失败白费一个 turn）；搜索改走 bash：
   - `monid` CLI（已装 `/opt/homebrew/bin/monid`，免费 TinyFish 端点优先）→ 加入 `_bash_policy._ALLOWED_BINARIES`
   - `Fathom` REST 付费兜底，仅当 `FATHOM_API_KEY` 存在时才注入提示
   - `web_fetch`（免费抓页）保留
   - 落点：`profiles/tui.yaml` 的 `agent_tools`、`_runtime.py` 的 `MONID_NOTE` / `FATHOM_NOTE`
2. **UA 覆盖**：`FRONTIER_AGENT_LLM_USER_AGENT`，在 `OpenAIClient` 集中注入（抽出 `_build_default_headers`），
   解决网关屏蔽 `AsyncOpenAI/...` UA。
3. **完成判定**：`apodex/task_runner._is_complete_run` 改为 `answer_status == "complete"` 全路径权威。
   原先仅 reporter_llm 生效，导致 ReAct 正常结束被误判未完成。
   回归测试 `test_features.py::test_workflow_own_complete_status_beats_no_tool_stop`。
4. `uv.lock` 大幅变动（uv 重解析）。

### macapp：原生 macOS 客户端（新增）

两块新代码，均未进 git：

**`apodex/bridge/`** — Python JSONL 桥接层，7 文件
（`protocol.py` / `runner.py` / `sink.py` / `observer.py` / `approver.py` / `control.py`）。
`BridgeSink` 是行模式 `Renderer` 的 drop-in 替换，与 TUI 的 `tui/sink.py` 同一套路：
只换 `session.r`，引擎和 observer 一行不动。测试 `apodex/tests/test_bridge.py`。

**`macapp/`** — SwiftUI 客户端，41 个 swift 文件 + `Package.swift` + `Scripts/{bundle,dmg}.sh`。
三栏布局（`SessionSidebar` / `ConversationColumn` / `InspectorSidebar`），
自带轻量 `TestRunner` 测试框架（当前 75/75 通过）。
产物：`FrontierAgent.app` 2.8M、`FrontierAgent.dmg` 压缩后 1.3M。

阶段进度：

| 阶段 | 状态 |
|---|---|
| P0 桥接层实现 + 验证 | ✅ |
| P1 Swift 骨架、打包、菜单、图标 | ✅ |
| P2 事件解码与进程管理 | ✅ |
| P3 端到端打通 | ✅ |
| P4 三栏 UI 与进度显示 | ⬜ |
| P5 交互闭环 | ⬜ |
| P6 内存回归与收尾 | ⬜ |
| P7 模型配置数据层 | ✅ |
| P8 模型切换与 env 注入 | ✅ |
| P9 Composer 模型/模式切换器 | ✅ |
| P10 Settings 窗口 | ✅ |
| P11 会话管理（列表/重命名/删除/揭示） | ✅ |
| P12 三档权限模式（ask / auto / bypass） | ✅ |

### P12：三档权限模式

`(auto_approve, auto_for_me)` 两个布尔原本散落在判定处，改为由 `runner.py` 的
`_PERMISSION_FLAGS` 单一映射表持有，`_permission_mode()` 反查它得到名字 ——
判定顺序只写一遍。

**切换不重启子进程**，这是与模型/工作流切换的关键差别：
`TerminalObserver.on_tool_start` 每次调用都从 approver 现读 `auto_for_me`，
`confirm` 现读 `auto_approve`，所以改字段即刻生效，只需一条 `set_permission_mode`，
不走 `--resume`。已挂起的审批请求刻意不动 —— 替用户解决掉他正盯着的确认框，
比让他多点一次更糟。

`PermissionModeStore` 按应用全局持久化，不随会话存：模式描述的是当下想怎么工作，
不是某段对话的属性，否则恢复旧会话会静默重新武装当时的 `bypass`。

UI 上只有 `bypass` 点亮警示色。`auto` 是多数人的常态，给它上色会把警示消耗在常态上，
真正跳过风险评估的那一档就没有更响的信号了。

顺带收口两处测试可见性：`AgentProcess.Configuration.arguments` 改 `public`，
`PermissionMode` 补 `pausesForApproval`（UI 判断该不该显示「等待确认」，
与 `isElevated` 语义不同，不可混用 —— 后者只标 `bypass`）。

### 修复 1：右侧任务栏全程不动

**表现**：任务栏从启动到结束一动不动，从不显示任务列表。

**这不是渲染 bug。** 链路逐段验过全好：`todo_write` 在 `apodex/profiles/react.yaml:18` 工具集里 →
`apodex/observers.py:596` 拦结果转面板（`:603` 调 `self.r.todos(get_todos())`）→
`BridgeSink.todos()` 发 `todos` 事件 → `Bridge/EventDecoder.swift:197` 解码 →
`AppModel.todos` → `InspectorSidebar` 读取。
实跑一次工具，wire 格式与 Swift 解码器字段名完全对得上：

```
wire form -> [{"content": "Read the config", "status": "completed", "glyph": "✓", ...}]
```

**根因在最上游**：`apodex/profiles/react.yaml` 的系统提示**一个字都没提这个工具**
（grep `todo|plan|checklist` 只命中第 18 行的工具名本身）。
工具挂着但提示从不要求使用 → 模型不主动调 → `get_todos()` 恒空 → `todos` 事件一次没发 → 面板停在初始态。

`apodex/observers.py:670` 的周期提醒救不了这个局：`:676` 的条件是 `if todos:` —— **列表非空才提醒**。
设计意图是「别让长任务偏离既有计划」，不是「让它先立个计划」。于是形成自锁：
没有计划 → 不提醒 → 永远没有计划。

**修法**（两个方案里用户选 A：写进提示，而非在 observer 里强制）：

- `prompts.py:50` 新增 `_PLAN_TOOL_ADDENDUM`，交代何时建计划 + 维持恰好一个 `in_progress`。
  措辞刻意与 observer 那条提醒对齐，否则长任务会同时收到两套互相矛盾的指令。
- **条件追加是关键**：benchmark 从不绑 `todo_write`，却与 TUI 共用同一个 `get_react_system_prompt`。
  无条件追加等于向评测宣传一个不存在的工具 —— 正是诱发幻觉调用的形状。
  照既有 `BOARD_PROMPT_ADDENDUM` 模式，用 `prompts.py:107 plan_tool_addendum(tool_names)` 做 gate，
  接在 `nodes/main_agent.py:827`，紧邻 823 行的 board addendum。
- 已验证 benchmark 提示逐字节不变；`_REACT_BASE` 未触碰 —— 该基座与训练分布逐字节对齐，
  连 ASCII 撇号和行尾空格都是 load-bearing 的。
- CLI/TUI 共用同一 profile，所以终端侧那个面板也会一起活过来（此前同样从不动）。

### 修复 2：默认上下文改 256K

- `ModelProfile.swift:50` `contextWindow` 默认 `128_000` → `262_144`，对齐
  `apodex/profiles/react.yaml` / `agent_team.yaml` 的 `OPENAI_CONTEXT_WINDOW:-262144`。
  （app 只走这两个 profile；同目录的 `research.yaml` / `coding.yaml` 仍是 128000，但 app 不走那条路。）
- **顺带修掉一处用户未提及的问题**：`ProviderEditor.swift:233` 在 `/v1/models` 探测导入路径上
  **另外硬编码了一遍 128k**，绕过默认值 —— 而那恰是批量拿到模型的主路径。
  光改默认值的话，导入的模型仍然是 128k。删掉该参数、回落默认值，单一来源。
  （Anthropic 分支的 `200_000` 是真实规格，保留。）
- `ModelConfigTests.swift` 补一条测试钉住 262144 —— 这两个数已经漂移过一次。

**验证**：ruff / pyright / pytest 全绿；swift 66/66（新增 1 条）；DMG 重新打包。

### 修复 3：Settings 里点「添加模型」直接闪退 + 获取到的模型不对

用户报告两件事，实为一因两果。崩溃报告：`EXC_BREAKPOINT`，主线程，
`ProviderEditor.binding(for:) → fatalError`。

**崩溃根因** —— `binding(for:)`（原 `ProviderEditor.swift:115`）用
`firstIndex(where:)` 找不到模型时调 `fatalError`。而 `addModel` 先把空模型
`append` 进数组、再赋给 `editingModel` 触发 sheet：SwiftUI 求值 sheet 闭包的时机
与数组写入不保证同序，`onDelete` 之后 sheet 仍持有旧 id 也会走到同一分支。
`fatalError` 把一个可恢复的时序问题变成了进程终止。

- 改为返回 `Binding?`，找不到就显示 `MissingModelNotice`（一句说明 + 关闭按钮）。
- `addModel` 追加的空行现在由 `sheet(onDismiss:)` → `discardEmptyModels()` 清理，
  取消编辑不再留下无 id 的空模型（这也是喂给 `binding(for:)` 的坏数据来源之一）。

**「获取的模型不对」** —— 不是乱来，是 URL 拼接对畸形输入静默产出坏 URL：
`URL(string:).appendingPathComponent("models")` 会接受几种看起来没问题的输入，
然后请求一个不可能作答的地址，而错误信息只说「获取失败」。三种实际会遇到的：

| 粘贴的内容 | 旧行为 |
|---|---|
| `  https://…/v1 `（带空格） | 空格变 `%20` 进 path |
| `api.deepseek.com/v1`（无 scheme） | 被当相对路径 |
| `https://…/v1/chat/completions`（照抄文档） | 变成 `…/chat/completions/models` |

新增 `ModelFetcher.normalizedBase(_:)` 统一规范化：trim、缺 scheme 补 `https`、
去尾斜杠、剥掉误粘的 `chat/completions` 与 `responses`、非 http(s) 一律拒绝
（`http` 保留，本地运行时要用）。另把 401/403 从笼统失败里分出来 —— 说「key 被拒」
而不是「URL 不对」，否则会让人去改本来就对的那一栏。

**验证**：`swift build` 干净；`swift run FrontierAgentCoreTests` **75/75**
（新增 `ModelFetcherTests.swift` 9 条，钉住上表三种输入 + 空/纯空格/`ftp://` 拒绝
+ loopback 放行 + 两类错误文案互不越界）。

### 修复 3 的收尾：release 打包暴露的 `@testable` 问题

修复 3 在 debug 下全绿，但 `Scripts/dmg.sh release` 第一次直接构建失败：
`ModelFetcherTests.swift` 用了 `@testable import`，那只在 debug 配置可用。
仓库里其他测试文件（`ModelConfigTests.swift`、`CommandTests.swift`）用的都是普通
`import FrontierAgentCore` —— 现成写法就在旁边，我没照抄，是疏漏。

改法跟着 `ModelProfile.swift` 里已被测类型的既有约定走：`ModelFetcher`、
`normalizedBase`、`FetchError`、`errorDescription` 改 `public`，测试改回普通 import。
测试是独立 executable target（`Package.swift:42`），跨模块，所以 internal 拿不到。
debug 仍 **75/75**。

**产物**：`FrontierAgent.dmg` 1.3M，arm64，ad-hoc 签名，`hdiutil verify` 通过，
镜像内 app 签名完整。ad-hoc 无公证，首次打开需右键「打开」。

### 验收方法：字符串搜索不可作为判据

验收 shipped 二进制时踩了个坑，值得记下来。

先用 `strings` 搜新增的中文错误文案，四条全 0 命中，我一度归因于编码差异就往下走了。
这个解释站不住：同一函数里的 ASCII 常量 `chat/completions` 明明搜得到。
真实原因是 `strings` 默认按 ASCII 切分、丢弃含多字节字符的串；换 `grep -a`
做原始字节搜索，四条全部命中。方向猜对了，但在有矛盾证据时没验证就下结论 ——
那处矛盾本该让我立刻停下。

即使修好编码，字符串搜索本身也不够：编译器会内联和去重字面量，
所以出现了 `添加供应商` 命中、同一文件的 `编辑供应商` 不命中这种分布。
**改用符号表**，那是编译产物的权威清单：

```bash
BIN=FrontierAgent.app/Contents/MacOS/FrontierAgentApp   # 注意可执行名带 App 后缀
nm -a "$BIN" | swift demangle | grep -oE "(ProviderEditor|ModelFetcher)\.[a-zA-Z]+" | sort -u
LC_ALL=C grep -a -c "model not in provider.models" "$BIN"   # 期望 0
```

结果：`ModelFetcher.{normalizedBase,fetchModels,FetchError}` 与 `ProviderEditor.body`
均在，旧 `fatalError` 消息常量 0 命中。`nm -u` 仍有 1 处 `fatalError` 引用，
那是 Swift 标准库通用符号（数组越界等都走它），不是被删的那处 —— 判据是消息常量已消失
且 `binding(for:)` 现在返回可选。

### 修复 4：选了配置好的模型，没打勾、也真的没选中

用户报告「选了模型没显示打勾，不知道有没有选中」。怀疑是对的，而且比看起来严重：
在最常见的路径上，点了**等于没点**。三个独立 bug 叠在一起，第三个是根因。

**Bug 1 —— 打勾画了但看不见**（`ComposerControls.swift`）。菜单项用
`Label(label, systemImage: "checkmark")`，而 macOS 菜单会丢掉 `Label` 的图标只渲染
文字，于是选中项和未选中项外观完全一致。逻辑没错，是这个写法在菜单里不生效。
改用 `Toggle(label, isOn:)` 交给系统画勾，顺带获得无障碍选中态。model 与 mode
两个菜单同一毛病，一起改。

**Bug 2 —— guard 校验错了对象**（`AppModel.swift`）。原来是
`guard resolvedSelection() != nil else { return }`：查的是**当前**选择能否解析，
而不是要切到的**目标**。新增 `isSelectable(_:)` 校验目标 id，并显式放行 repository
default 的哨兵，否则从配置模型切回默认又会被挡住。

**Bug 3（根因）—— 两个哨兵 UUID 语义不同、类型相同**（`ModelProfile.swift`）。
`selectedModelID` 存的是 `ProviderModel.id`，但 `loadSelection()` 在无存档时返回
`ModelProfile.repositoryDefault.id`：

| 常量 | 值 | 语义 |
|---|---|---|
| `ModelProvider.repositoryDefault.id` | `…0000` | provider |
| `ModelProfile.repositoryDefault.id` | `…0001` | profile |
| `ModelProfile.repositoryDefault.modelID` | `…0002` | **model —— 该用这个** |

两者都是 `UUID`，编译器无从抱怨。于是全新安装时 `init` 把 `…0001` 写进
`selectedModelID`，那个 id 不属于任何 provider 的 `models`，Bug 2 的 guard 再把
后续每次切换全部拒掉。**这才是「选了没反应」的真正原因** —— Bug 1 只是让它看起来
像个显示问题。顺手把 `AppModel` 里三处硬编码 UUID 字面量换成具名常量，
以后改名会暴露同类不匹配。

**一条既有测试把 bug 钉成了「正确行为」**：`ModelConfigTests.swift` 原本断言
`loadSelection()` 返回 profile id。修复后它失败，是它错而非代码错 —— 已改为断言
`modelID` 并写明原委。这也是这个 bug 能在 75 条测试下溜过去的原因。

**验证**：debug 与 release 均构建干净；`swift run FrontierAgentCoreTests`
**81/81**（新增 `AppModel model selection` 6 条，钉住全新安装 → 配置 → 选中 →
生效 → 重启仍在，以及未知 id 被拒）。`AppModel` 是 `@MainActor` 而 harness 同步，
测试用 `MainActor.assumeIsolated` 包住取值、断言留在闭包外（`TestRunner` 非
`Sendable`）；`main.swift` 顶层确实在主线程，所以这是断言而不是绕过。

**产物**：重打 `FrontierAgent.dmg`（1.3M，arm64，校验与镜像内签名均通过）。
先前那个镜像早于本次修复 26 分钟，不含修复 —— 拿旧包验证会得出错误结论，
装之前先退出并删掉 /Applications 里的旧版本。

**尚未验证**：没有真机点开菜单确认勾可见。`Toggle` 的渲染只能人眼确认。

### 两处自我更正

其一：本轮我先说 `deleteProvider` 会在删除无关 provider 时无故重置选择 —— 看错了，
它的 `contains` 条件本来就正确，未改动。

其二：上一轮我说 DMG 从 1.3M 涨到 2.3M 并猜是 debug 产物 —— 读错了。
`dmg.sh` 打印的 "2.3M" 是**挂载卷容量**，`ls` 报的压缩后镜像才是 1.3M，与之前一致。
无体积回归，无需追查。

### 开发命令

```bash
uv sync --locked --extra dev --extra sandbox --extra document-readers --extra hf-space --extra eval
uv run ruff check frontier_agent/ apodex/ benchmarks/ workflows/ plugins/ deploy/ tools/ scripts/
uv run pyright
uv run pytest -q
uv run python tools/import_smoke.py --stage 1   # 分层依赖检查

cd macapp && swift run FrontierAgentCoreTests   # Swift 测试
bash Scripts/bundle.sh && bash Scripts/dmg.sh   # 打包
```

`pyright` 必须先装 eval extras 才跑得通（`benchmarks/` 在 include 集里且 import `harbor` / `datasets`），
CI 因此把它排在第二次 `uv sync` 之后。
测试几乎不用 mock 框架，惯用法是 `monkeypatch.setattr` + `SimpleNamespace` +
手写返回真实 `LLMResponse` 的 async stub。

### 待办

- 实测 DMG：多步任务确认右栏逐项推进；单句问题确认不会硬塞一个无意义清单。
- 修复 4 的勾选**只能人眼确认**：Settings 配一个模型 → composer 右下角菜单点它 →
  勾出现在它旁边、chip 从 "Default" 变成模型名 → 退出重开勾还在。
  `Toggle` 在菜单里的渲染无法用测试覆盖。
- 修复 3 的崩溃**未能复现原始触发顺序**。崩溃报告只给到 `fatalError` 所在帧，
  看不出当时是「点添加模型」还是「删除后 sheet 残留」。两条已知路径现在都不终止进程，
  但这是从代码推出的结论，不是复现验证过的 —— 若再撞到，需记下点击顺序。
- P4 / P5 / P6 未开工。
- P12 的权限模式**只作用于 jsonl 桥接路径**。`apodex/cli.py` 里 TUI 的
  `TerminalSession` 仍只收 `auto_approve=args.yes`，所以终端用户拿不到三档。
  文档已写明这个边界，但这是个待收口的分叉，不是终态。
- `macapp/` 与 `apodex/bridge/` 尚未纳入 git，也未加进 `.gitignore` —— 需决定提交还是忽略。

### 安全注意

- `.env` 含真实 key（OPENAI / JUDGE / HF / SERPER / JINA / SUMMARY / READDOC / FATHOM 等），
  读写一律脱敏，不要把值写进任何日志或提交。
- 不要将真实密钥粘贴进对话、日志、Issue 或公开截图；误暴露后应撤销并轮换。

### 2026-11-29 · Windows native preview and desktop bridge

Added a WPF native Windows client with WSL2 execution of the existing FA ReAct /
Agent Team workflows. Includes model groups, manual model discovery, selected-model
picker, reasoning effort, original-request retry, approvals, streaming/tool process,
Markdown export and output-folder access. Settings are protected using Windows
DPAPI. Windows ego-browser is called by the host over the trusted JSONL pipe; the
WSL engine does not receive browser paths or Windows login state. Browser scripts
remain stdin data and the host strips model credentials from browser children.

Mac cross-compilation succeeds. Tests exercise actual framework bootstrap/import,
hello/ping/shutdown, browser request correlation/cancel, selected-model behavior,
retry state and Markdown parsing. `Windows native desktop` adds actual Windows
launcher, WPF math/layout/DPAPI checks and self-contained x64 archive builds.
Full WSL2 + real provider + real Windows ego lite remains unverified on a physical
Windows machine. This preview requires WSL2 and separately installed FA dependencies.

### 2026-11-29 · Native math and table rendering

Android 0.6.1, iOS 0.2.4 (6), macOS 0.1.1 and Windows 0.1.0 now render common
LaTeX math locally, with inline/display delimiters, fractions, scripts and sums.
Apple clients share a native SwiftUI/SwiftMath component. Android uses native
JLaTeXMath drawables; Windows uses WPF-Math. No WebView or remote rendering/CDN.
Unsupported or incomplete math remains visible as source; message copy/export
continues to preserve the complete original Markdown.

Tables protect pipes inside escaped text, code spans and formulas, use a stable
column count and widths, fill missing cells, respect alignment and scroll
horizontally. Code fences remain literal, with native headings, lists and links.
Mathematical fixtures include formula-in-table and narrow-width screenshots.
Dependencies are version-pinned and third-party/font notices ship with the apps.

Verification so far: Apple parser 14 checks; macOS core 100 checks; iOS core 146,
Codex/relay 82, settings 27; iOS simulator build; Android native renderer 11 checks
and two widths, plus existing copy/retry/background suite 35 checks. Windows CI
46247418041 passed 20 core checks, three WPF layout snapshots, native formula and
DPAPI checks, plus 35 Python bridge checks. Final package checks are recorded in
`docs/releases/mobile-v0.6.1.md` once artifacts are assembled.

### 2026-11-29 · Formula rendering final review

Actual iPhone simulator screenshots exposed a vertical flip in the image generated
from the SwiftMath layer. The iOS renderer now draws directly into the correctly
transformed graphics context. Light and dark chat screenshots show upright inline,
display and table formulas; build 0.2.4 (6) is simulator-tested, not reinstalled on
the user's physical iPhone. Screenshot: `docs/mobile/screenshots/ios-richtext-0.2.4.png`.

A shared delimiter rule in each platform now protects only balanced code/math spans
inside tables. Currency signs and incomplete streaming input cannot merge columns;
numeric formulas and exact-length code delimiters remain supported. Android avoids
newer String.repeat APIs to retain its minimum API 26 requirement. Apple parser has
20 checks; local Windows core has 24 (two extra Windows-only cases run in CI).
Windows CI additionally installs the EXE, renders from the installed app, and uninstalls.

Final verification for source `c3701be`: mobile CI 46249635140 and Windows CI
46249635135 succeeded. Android renderer has 17 checks; both APKs retain the prior
signing certificate and API 26. Windows 26 checks, bridge 36 checks, three layout
sizes, installed-app rendering and silent uninstall passed. Mac DMG verifies,
includes 12 math-font files, launches and records a clean source revision. iOS
light/dark simulator chat screenshots passed after the coordinate fix. Physical
Windows/Android validation and this build's physical iPhone installation remain
outside this run. The temporary iPhone simulator was removed and Android emulator
shut down. The accidentally overwritten local 0.6.0 APK was restored byte-for-byte
from the existing public release; no old published asset or tag was changed.
