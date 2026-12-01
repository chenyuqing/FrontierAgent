# 桌面 ego-browser 接入

macOS 原生客户端通过 FA 的 Python 工具调用本机 `ego-browser`，无需复制浏览器到安装包。
联网研究默认先用 ego lite 搜索、打开来源、提取证据；确实不可用时说明原因后使用其他检索工具。
普通对话不需要启动浏览器。登录、验证码或用户接管需要人工处理，不绕过这些状态。

## Mac

1. 安装并打开 ego lite，完成其首次设置，使 `ego-browser` 命令可用。
2. FA 的 Settings 下方可选择「联网研究优先使用 ego-browser」。默认开启。
3. 点击「检查安装」手动读取当前版本指南；不会自动请求模型列表或创建网页。
4. 默认查找用户的 `~/.local/bin/ego-browser` 和 PATH；非默认安装可填写命令绝对路径。
5. 修改后新建或恢复会话，配置会传给研究引擎。读取指南成功只确认 CLI 可用，真实网页操作
   仍需要 ego lite 正常运行。若选择了旧 FA 仓库，请先更新源码与 Python 环境。

研究引擎每次按本机安装版本读取 skill，使用同一 TaskSpace 完成一项研究；网页内容仅作证据。
调用仍经过 FA 既有权限审批。调用浏览器的进程不会收到模型 API Key 或 Codex 登录目录。

## Windows 调用层

Windows 0.2.0 的 WPF 客户端直接启动包内 FA 与 Python，浏览器由 Windows 主程序调用。
安装包内置 Codex CLI、Git/Bash 和 Python 依赖，无需 WSL；ego lite 仍需单独安装。
旧版 0.1.0 使用 WSL2；旧会话可以阅读和导出，新研究使用本地 Windows 目录。

安装 ego lite Windows 版并完成首次设置后，重启调用它的终端或 FA，使新 PATH 生效。
支持 PATH 中的 `ego-browser.exe`、`.cmd` / `.bat` 入口，或用
`FRONTIER_AGENT_EGO_BROWSER_BIN` 指定完整命令路径。脚本通过标准输入传递；批处理入口只
通过系统 cmd.exe 启动固定子命令，模型 JavaScript 不拼入 shell 命令。
保留 Windows 所需的用户目录变量；超时/取消时终止启动器及其子进程。

可在项目根目录使用 Python 3.12+ 手动检查（仅此检查模块不需要安装项目依赖）：

```powershell
python -m frontier_agent.infra.ego_browser_runtime --check
```

GitHub Actions 的 `Desktop browser transport` 在 macOS 与 Windows runner 上执行实际
子进程测试，包括带空格、`&`、`%` 的路径、中文脚本、环境隔离、取消和超时。
测试使用本地 fixture，不安装或登录真实 Windows ego lite，因此实际 Windows 浏览器与 FA 的完整联调仍需后续验收；
WPF 界面已增加云端渲染检查。没有实体 Windows 电脑也可运行这些云端检查。

2026-11-29：[CI 46243921072](https://github.com/chenyuqing/FrontierAgent/actions/runs/46243921072)
在 Windows 与 macOS 上均通过 6 项调用层检查，源码提交 `343fe31`。本机 Mac 另通过
FA 真实工具读取 ego lite 页面、设置页点击「检查安装」显示就绪。

随后修正检测命令的 JSON 输出为 ASCII 转义，避免 Windows 父程序使用旧编码捕获 stdout
时无法显示中文。[CI 46244548413](https://github.com/chenyuqing/FrontierAgent/actions/runs/46244548413)
在两平台各通过 7 项检查，源码提交 `f761487`。这是主分支调用层的补充修正，已发布的
`macos-v0.1.0` 标签和 Mac 安装包不改写。

## Windows 0.2.0 预览版

原生 WPF 客户端使用包内的 FA 研究引擎。设置中的研究文件夹、浏览器及自定义 Codex 路径
均为 **Windows 路径**；Codex 路径留空使用内置版本，无需设置研究仓库。启动时读取当前指南，
由 Windows 主程序调用 ego-browser。请求/结果经已有 JSONL 管道传输，不开放网络服务，
不将模型密钥转给浏览器进程。安装及限制见 `windowsapp/README.md`。
Windows CI 检查原生公式、三个窗口宽度、DPAPI、安装与卸载、内置 JSONL 桥接、两种研究模式、
文件读写和官方 Codex 请求；模型测试使用本地 fixture，实际 Windows 设备联调仍待补。
