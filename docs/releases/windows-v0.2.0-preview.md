# Windows 0.2.0 内置运行时预览

验收日期：2026-12-01。安装包源码提交：`c48c8828e1d3d6dc723234822db631b2d132d2a5`。
分支：`codex/windows-bundled-runtime`。已于 2026-12-01 发布
[windows-v0.2.0 预览版 Release](https://github.com/chenyuqing/FrontierAgent/releases/tag/windows-v0.2.0)，
标签指向上述已验收构建提交；未合并主分支。

## 使用

安装 EXE，或解压 ZIP 后运行 `FrontierAgent.exe`。设置中选择研究文件夹，点击「检查研究环境」，
再配置 API 模型，或点击「登录 Codex」并配置 `codex_cli` 模型组。

安装包包含 FA、CPython 3.12.10、MinGit 2.52.0.windows.1、完整官方 Codex CLI 0.172.0
和 .NET 运行时，不需要 WSL、系统 Python、Node.js 或独立 CLI 安装。
ego lite 浏览器仍需单独安装；模型服务需要网络和用户自己的配置或登录。
详细步骤见 [Windows 使用说明](../../windowsapp/README.md)。

## 产物

| 文件 | 字节数 | SHA-256 |
| --- | ---: | --- |
| `FrontierAgent-windows-0.2.0-x64-Setup.exe` | 257975921 | `9853be7136158b990ef8b1a365f7c25e880e03b953fc06e126e5f97f18abeab1` |
| `FrontierAgent-windows-0.2.0-x64.zip` | 419270779 | `6862647444e1a281f3a6be01a2fe7ea6f48c34323f0177475e69da1e7d0370c3` |
| `FrontierAgent-windows-0.2.0-mingit-sources.zip` | 684199201 | `faaaf08d006c613ad9766b237ddc77d314b52dc2b9fe2c4fac9fc1cc19d29fcd` |

Release 同时提供安装包校验清单和源码附件校验清单。源码附件包含 MinGit 版本清单中的
51 个组件所对应的 49 份上游源码归档，保留 PKGBUILD、补丁和来源/哈希映射；运行 FA 无需下载。
发布后核对 GitHub 的五个附件状态、大小和 SHA-256，均与本地一致。

[Windows CI 46571816767](https://github.com/chenyuqing/FrontierAgent/actions/runs/46571816767)
全部成功，产物名 `windows-native-x64`。本地下载后重新校验两个文件的 SHA-256、源码提交标记
及 `Runtime/manifest.json` 中全部 11641 个文件，均通过。

## 验证范围

- Windows 30 项核心检查，包括真实交互进程启动和浏览器命令入口；Linux 35 项桥接检查。
- 清理开发工具 PATH 后，仅使用包内 Python、Bash、Git 和 Codex 运行。
- 中文及空格路径、DOCX/XLSX/PPTX 往返、实际文件工具、路径映射、下载锁、输出上限、超时子进程回收。
- 深度研究和团队研究均完成本地 HTTP fixture 请求、实际 Python 工具执行、结果返回和正常退出。
- 官方 Windows Codex 实际发出 Responses 请求，并确认其内置工具已关闭，工具循环由 FA 执行。
- 安装到 `FA 安装 & space`，验证安装后 JSONL 桥接、两种模式、Codex/Bash 探测、三个宽度的 WPF 渲染、DPAPI，再静默卸载。
- 下载后查看安装版 420 / 760 宽度截图，确认中文、行内及展示公式、表格和代码可见。
- 本地 Python 分组回归 69 + 101 + 208 项通过；修改文件的 Ruff 与 diff 空白检查通过。

模型请求使用本地 fixture，没有验证用户账号的线上推理。尚未在实体 Windows 设备进行完整
操作验收，也没有可信发布者代码签名。真实 Windows ego lite 网页操作仍需设备联调。

部分 Python 测试合并运行时存在既有状态交互：Codex、文件系统和路径授权测试一起运行有
2 项失败（273 项通过），原始主分支可复现相同结果；分组运行通过。本次不声称全仓测试全部通过。
