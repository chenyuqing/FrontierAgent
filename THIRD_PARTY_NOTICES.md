# 第三方来源与许可

本文件是组件清单，不替代各组件的完整许可。根目录 `LICENSE` 保留上游 Apache-2.0；
文件自带的版权与许可说明继续有效。

| 组件 | 用途 / 固定来源 | 许可与记录 |
| --- | --- | --- |
| ApodexAI/FrontierAgent | 桌面框架、TUI、工作流及评估代码 | [Apache-2.0](LICENSE)；[上游仓库](https://github.com/ApodexAI/FrontierAgent) |
| OpenAI Codex（Android） | 官方 0.172.0 ARM64 / x86_64 执行文件，构建时下载 | [LICENSE](androidapp/app/src/main/assets/codex/LICENSE)、[NOTICE](androidapp/app/src/main/assets/codex/NOTICE)；版本/哈希见 `androidapp/prepare-codex.py`、`codex-binaries.json` |
| OpenAI Codex（iOS） | 官方 0.130.0 ARM64 Linux musl 执行文件 | [LICENSE](iosapp/Runtime/Notices/codex-LICENSE)、[NOTICE](iosapp/Runtime/Notices/codex-NOTICE)；[固定来源](iosapp/Runtime/versions.json) |
| OpenMinis/ish-arm64 | iOS 内进程 ARM64 Linux 解释内核，关闭 JIT | [许可](iosapp/Runtime/Notices/ish-LICENSE.md)、[GPLv3](iosapp/Runtime/Notices/GPL-3.0.txt)、[iOS 附加声明](iosapp/Runtime/Notices/ish-LICENSE.IOS) |
| Alpine 3.21.3 / BusyBox | iOS 最小 guest 文件系统 | BusyBox [GPL-2.0-only](iosapp/Runtime/Notices/GPL-2.0.txt)；来源见 [Runtime 说明](iosapp/Runtime/Notices/THIRD-PARTY.md) |
| musl | iOS guest 标准库 | [版权和 MIT 许可](iosapp/Runtime/Notices/musl-COPYRIGHT) |
| FrontierChallenge 及其他评估材料 | 保留上游评估框架 | 各子目录自己的许可与数据来源；许可受限数据不在本仓库 |

Python 依赖版本见 `pyproject.toml` / `uv.lock`；Android 构建工具见 `androidapp/build.gradle`。
下载和构建工具不等于随 App 一起分发的组件。iOS 的内核源码版本、下载哈希、构建脚本及
C 桥接源码均在 `iosapp/Runtime` / `iosapp/Scripts` 中。

## 源码与二进制分发

公开仓库包含 FA 源码和构建材料；Android APK 通过 GitHub Releases 分发，包含 Codex 的 LICENSE、NOTICE 与固定来源记录。
macOS DMG 分发原生客户端，包含本项目 LICENSE / NOTICE 与源码提交号；不捆绑 Python、Codex 或移动端 guest 运行时，SwiftUI / AppKit 由 macOS 提供。Mac 源码标签为 `macos-v0.1.0`。
iOS 目前只发布源码，不公开个人开发签名 IPA、预编译内核或 guest 文件系统。
准备脚本从固定的官方或上游地址下载组件并校验哈希。运行脚本不会改变这些组件的许可。

包含 GPL 组件的分发需要按相应许可处理完整对应源码、修改、构建脚本和许可文本；
下载地址或本说明不能代替实际应提供的对应源码。iSH 的 `LICENSE.IOS` 处理其所述的 App Store
条款冲突，不免除其余 GPL 要求，也不表示已经通过 App Store 审核。

参考设计：[OpenMinis/MinisSkills/codex-on-ish](https://github.com/OpenMinis/MinisSkills/tree/main/codex-on-ish)。
FA 使用原生 UI 和网络转发；没有引入该示例中的版本伪装、合成证书、模型列表补丁或 OAuth 轮询脚本。
