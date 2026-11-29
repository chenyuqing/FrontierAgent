# FA for macOS

原生 SwiftUI / AppKit 客户端，通过 JSONL 子进程桥接本机 Python 研究引擎。
当前发行版 **0.1.1**，支持 **macOS 14+ / Apple Silicon**；未提供 Intel 包。

## 下载与使用

从 [GitHub Release](https://github.com/chenyuqing/FrontierAgent/releases/tag/mobile-v0.6.1)
下载 `FrontierAgent-macos-0.1.1-arm64.dmg`，将 App 拖入 Applications。
包内含安装说明、许可证和精确源码提交号。Mac 源码标签为 `macos-v0.1.1`，
与 Android、Windows 安装包在同一 Release 分发。

**DMG 未捆绑 Python 和 Codex CLI。** 需要本机运行环境；先安装 Git 和
[uv](https://docs.astral.sh/uv/getting-started/installation/)，再执行：

```sh
git clone --branch macos-v0.1.1 https://github.com/chenyuqing/FrontierAgent.git
cd FrontierAgent
uv sync --frozen
```

首次打开选择这个源码目录与独立工作目录，再到 Settings 配置模型。已有项目环境的用户
可以直接选择原目录。Codex 接口需要另行配置本机官方 CLI；终端入口仍为 `run-codex.sh`。
GUI 调用 Python 桥接，不通过 `run.sh` 启动。

Settings 下方新增浏览器选项：默认优先使用本机 ego-browser，可手动「检查安装」并设置
自定义命令路径。浏览器另行安装；修改从下次新建或恢复会话生效。
详细行为与 Windows 调用层范围见 [桌面浏览器接入](../docs/desktop-browser.md)。

本版只有 ad-hoc 签名，未经过 Apple 公证。首次打开若被阻止，核对来源后可按
[Apple 说明](https://support.apple.com/102445)在「系统设置 → 隐私与安全性」选择
「仍要打开」。不需要禁用 Gatekeeper；受管理设备可能禁止例外。

## 构建

需要 Swift 6 工具链和 macOS SDK，可使用完整 Xcode 或兼容的 Command Line Tools。
以完整 Xcode 为例，在仓库根目录执行：

```sh
export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
swift run --package-path macapp FrontierAgentCoreTests
FA_REPO="$PWD" swift run --package-path macapp FrontierAgentCoreTests
bash macapp/Scripts/dmg.sh release
```

第二条测试命令额外验证真实 Python 子进程握手、ping 与正常退出，不提交模型请求。
不要设置 `FA_LIVE=1`，除非准备调用已配置的真实模型。

输出：`macapp/dist/FrontierAgent-macos-0.1.1-arm64.dmg`。
脚本会重新编译、使用与手机端一致的狗头图标、加入 LICENSE / NOTICE / SOURCE.txt，
签名后挂载 DMG 检查架构、App 签名和 Applications 快捷方式。
源码提交号与工作区状态记录在 SOURCE.txt；公开包应从干净提交构建。

## 数学与表格显示

对话使用与 iOS 共用的原生 Markdown / SwiftMath 组件；支持常见 LaTeX 分式、根式、上下标和求和。
行内公式与文字连续排版，表格统一列宽与行高，长公式/表格/代码可横向滚动。
公式字体与许可证随 App 打包，渲染无需联网；复制导出保留源码。完整 TeX 文档和自定义宏不支持。

## 能力与范围

- 支持桌面研究引擎、模型配置、流式过程、权限审批、会话和输出目录。
- 保留桌面引擎工具能力；需要的外部工具仍由本机提供。
- 移动端有独立实现，生图、分享和后台等功能不能以移动端列表推断 Mac 支持。
- 应用运行时依赖本机 Python 环境，尚不是无需配置的独立安装包。
- Intel、其他 Mac 和最低 macOS 14 真机尚未覆盖本次验证。

2026-11-29：Apple Silicon / macOS 27.2.1 / Xcode 27.2 上通过 100 项核心检查及
3 项真实 Python 子进程检查；真实模型请求未启用。DMG 镜像、包内签名、ARM64 架构、
首次启动设置界面与正常退出已检查。FA 工具实调本机 ego-browser 成功读取网页；
浏览器调用层及权限/提示词测试通过 33 项。本机验证不代表 Apple 公证或所有 Mac 均已测试。
