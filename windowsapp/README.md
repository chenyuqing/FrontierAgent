# FA Windows 原生客户端 0.3.0（预览）

Windows 10/11 x64 原生 WPF 客户端。安装包内置 .NET、FA 研究引擎、Python 3.12.10、
Git/Bash 和 Codex CLI 0.172.0，无需安装 WSL、Python、Node.js 或另行下载 CLI。
运行模型仍需网络及你自己的模型服务配置或 Codex 登录。

## 首次使用

1. 运行 `FrontierAgent-windows-0.3.0-x64-Setup.exe`，或解压便携 ZIP 后运行 `FrontierAgent.exe`。
2. 打开设置，选择研究文件夹；默认是用户目录下的 `FA-Workspace`。点击“检查研究环境”。
3. 使用 API 时，在模型组填写端点、密钥和模型；使用 Codex 时，点击“登录 Codex”，
   按官方设备授权提示操作，再添加 `codex_cli` 模型组并填写模型 ID。
4. 选择“深度研究”或“团队研究”后发送问题。

内置 Codex 使用当前 Windows 用户的 `~/.codex` 配置；不复制 WSL 或其他用户的登录信息。
可填写自定义 `codex.exe` 完整路径。登录状态可在设置中检查。
浏览器自动化仍需单独安装 Windows ego lite，可在浏览器设置中检查。

## 使用与升级

- 输入草稿按会话自动保存。最近研究按摘要加载，选择会话后读取完整记录。
- 研究进程中断后，打开原会话可检查工具记录与输出文件，再决定是否重试。
- Ctrl+Enter 发送；失败后可换模型并重试上一条请求。
- 研究模式随会话保存；继续旧会话使用其原模式，切换深度/团队研究请新建研究。
- 原生工具执行仍保留 FA 审批，以当前 Windows 用户权限运行。
- 文件工具和研究输出保存在所选研究文件夹，output 按钮直接打开本地结果目录。
- 关闭正在研究的窗口会最小化；停止任务后退出。退出时清理研究进程及其子进程。
- 模型组密钥由 Windows DPAPI 加密；聊天记录在 `%LOCALAPPDATA%\FrontierAgent`。
- 从 0.1.0 升级保留模型组与聊天记录，并将旧 Linux 默认路径改为本地研究目录。
  旧 WSL 会话可阅读、导出和打开原输出目录；继续研究请新建 Windows 会话。
- 卸载删除应用和私有运行时，保留聊天、研究文件和用户 Codex 登录。
- 更新运行时通过新版 FA 安装包完成，不修改系统 PATH 或系统 Python/Git。

## 构建与验证

```powershell
uv run --no-project --python 3.12 windowsapp/Scripts/prepare_runtime.py
dotnet run --project windowsapp/FrontierAgent.Checks -c Release
dotnet publish windowsapp/FrontierAgent.Windows -c Release -r win-x64 --self-contained true -o windowsapp/dist/app
windowsapp/dist/app/FrontierAgent.exe --runtime-check windowsapp/artifacts/runtime
& "${env:ProgramFiles(x86)}/Inno Setup 6/ISCC.exe" windowsapp/Scripts/setup.iss
```

归档版本和 SHA-256 固定在 `runtime-versions.json`，Python 依赖来自 `uv.lock`。
`Runtime/manifest.json` 记录完整文件校验值，`Runtime/Notices` 和各上游目录保留许可说明。
CI 在清理 PATH 后运行内置解释器，验证两种工作流的真实桥接、文件读写、中文路径、
Office 文件往返、命令超时与子进程回收，并检查安装、启动、渲染及卸载。
模型请求检查使用本地 fixture，不代表已验证用户账号的线上模型服务。

未完成 Windows 实体设备验收；安装包尚无可信发布者代码签名。
首次运行可能触发 SmartScreen，可核对随包 SHA-256。
