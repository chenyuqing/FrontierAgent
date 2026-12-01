# Windows 0.2.1 功能修复预览

日期：2026-12-01。分支：`codex/windows-bundled-runtime`。
安装包构建提交：`a44489182c2ca0e3375e6286735da4029233650a`。
已于 2026-12-01 发布
[windows-v0.2.1 预览版 Release](https://github.com/chenyuqing/FrontierAgent/releases/tag/windows-v0.2.1)。
标签指向上述已验收构建提交；未合并主分支。

## 修复

- 长中文输入不再触发控制通道 64 KiB 限制；支持 16 MiB 命令，超限内容会被明确拒绝。
- 首轮尚未完成就停止或断开后仍可恢复会话；换模型继续保留原上下文和输出目录。
- 历史会话显示并使用原研究模式，切换模式时新建研究。
- 启动阶段点击停止立即生效；会话切换和提交期间避免交错操作。
- 审批窗口允许使用主窗口停止按钮，取消、超时或进程退出时自动关闭；过期响应不再使任务失败。
- 停止状态正确保留，移除首次使用页面的旧 WSL 提示。

详见 [功能复查记录](windows-function-review-2026-12-01.md)。

## 安装与内置运行时

下载 `FrontierAgent-windows-0.2.1-x64-Setup.exe` 安装，或解压
`FrontierAgent-windows-0.2.1-x64.zip` 后运行 `FrontierAgent.exe`。
设置研究文件夹，检查研究环境，再配置 API 模型或登录 Codex。

内置 FA、CPython 3.12.10、MinGit 2.52.0.windows.1、官方 Codex CLI 0.172.0 与 .NET；
无需 WSL、系统 Python、Node.js 或独立 CLI 安装。ego lite 浏览器仍需单独安装。
使用模型需要网络以及用户自己的服务配置或登录。
升级保留模型组和聊天；旧 WSL 会话可阅读、导出，继续研究需新建 Windows 会话。

MinGit 版本未变化，对应源码附件复用 0.2.0 已校验的完整源码包；安装使用无需下载源码。

## 产物

| 文件 | 字节数 | SHA-256 |
| --- | ---: | --- |
| `FrontierAgent-windows-0.2.1-x64-Setup.exe` | 257923377 | `7038f5b75d41232bffc0179f58ba0891f3817a2fde1e618e4531cd0421a808d3` |
| `FrontierAgent-windows-0.2.1-x64.zip` | 419280684 | `08deac37416c76b7dee653c89374548948cfac931c354fbd0d395ae0c931cd66` |
| `FrontierAgent-windows-0.2.1-mingit-sources.zip` | 684199201 | `faaaf08d006c613ad9766b237ddc77d314b52dc2b9fe2c4fac9fc1cc19d29fcd` |

随附件提供 `SHA256SUMS.txt` 和 `SOURCES-SHA256SUMS.txt`。下载 CI 产物后，重新核对
EXE/ZIP 校验值、`SOURCE.txt` 构建提交、应用/核心库 0.2.1 版本、完整 ZIP 及
`Runtime/manifest.json` 中全部 11641 个文件，全部通过；包内桥接源码与构建提交一致。
发布前后均核对 GitHub 五个附件的状态、字节数和 SHA-256，与本地完全一致；公开标签也已核对。

## 验证范围与限制

[Windows CI 46628387922](https://github.com/chenyuqing/FrontierAgent/actions/runs/46628387922)
全部通过：36 项 Windows 核心检查、44 项 Python 桥接检查、清理开发工具 PATH 后的私有运行时、
深度/团队研究及官方 Codex 的本地 HTTP 请求、WPF 三个宽度的渲染、DPAPI、实际停止/审批交互，
以及中文/空格路径中的安装、安装后交互/会话恢复与静默卸载。
模型 fixture 不代表用户账号的线上推理验证。尚未完成实体 Windows 设备和真实 ego lite
网页操作验收；安装包没有可信发布者代码签名，仍作为预览版发布。
