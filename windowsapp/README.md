# FA Windows 原生客户端 0.1.0（预览）

原生 WPF 界面，Windows 10/11 x64，.NET 运行时随包提供；不用 Electron 或 WebView。
完整 FA 研究引擎在本机 WSL2 Linux 中运行；因此本版仍需安装 WSL2 和研究依赖。
没有 Windows 实体设备验收，云端检查覆盖原生构建、布局快照、桥接协议和子进程。

## 首次使用

1. 在 Windows 管理员终端运行 `wsl --install -d Ubuntu`，按系统提示完成重启与 Ubuntu 初始账户设置。
2. 在 Ubuntu 终端安装 git、Python 3.12+ 和 uv，然后：

```sh
git clone https://github.com/chenyuqing/FrontierAgent.git
cd FrontierAgent
uv sync --frozen
```

3. 运行 `FrontierAgent-windows-0.1.0-x64-Setup.exe` 安装；也可解压便携包运行 `FrontierAgent.exe`。设置中选择发行版和 Linux 路径，例如：
   - 发行版：`Ubuntu`
   - 仓库：`~/FrontierAgent`
   - 工作目录：`~/FA-Workspace`
4. 点击“检查研究环境”。模型组中填写端点和密钥，手动输入或获取并勾选模型。
5. 选“深度研究”或“团队研究”后发送问题。任务包含真实 FA 工具循环、审批和研究输出。

`codex_cli` 协议使用 **WSL 中安装并登录的 Codex CLI**，不复用 Windows 的登录目录。
浏览器使用 **Windows 上安装的 ego lite**，可在浏览器设置中手动检查。
未随包附带 WSL、Python、Codex CLI 或 ego lite。

## 使用

- Ctrl+Enter 发送；失败后可换模型并点击重试，无需重新输入。
- 每条消息支持复制，报告支持 Markdown 导出；output 按钮用资源管理器打开 WSL 中的结果目录。
- 数学公式使用本地原生排版；表格可横向滚动，代码块保持原始换行。
- 模型组与密钥通过 Windows DPAPI 绑定当前 Windows 用户加密存储。
- 会话记录保存到 `%LOCALAPPDATA%\FrontierAgent`，含研究内容，请按普通本地文件管理。
- 任务运行时关窗口会最小化，继续在后台运行。退出前先停止任务。
- 原生运行模式具有当前用户文件权限，工具执行保留 FA 审批。
- 本版尚未提供独立生图组设置，也不宣称与手机端所有功能完全一致。

## 构建

```powershell
dotnet run --project windowsapp/FrontierAgent.Checks -c Release
dotnet publish windowsapp/FrontierAgent.Windows -c Release -r win-x64 --self-contained true -o windowsapp/dist/app
```

包尚无可信发布者代码签名。首次运行可能触发 Windows SmartScreen；核对 Release 的 SHA256 后再运行。
参考 `.github/workflows/windows-desktop.yml`，云端构建和预览图会保存为 Actions 附件。
