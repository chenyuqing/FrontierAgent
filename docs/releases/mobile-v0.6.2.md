# FA 移动端 0.6.2

Android 0.6.2 / iOS 0.2.5 (10)

- 首页加入三个精选研究示例：美联储政策、Transformer 与 SSM、欧盟 AI 责任监管；展开可见两个医学专题。参考 Apodex 示例调整问题范围，点击时生成明确日期，只填入可编辑草稿，保留当前模式。
- 普通对话支持按需联网，联网问答优先查证，深度研究继续整理计划、证据与报告。手机内置网页工具无需单独配置搜索 API Key，直接接口和内置 Codex CLI 均可调用。
- 滑动时显示消息刻度，蓝点跟随阅读轮次；点击定位、闲置隐藏，并可一键回到底部。
- 历史列表增加可见的删除按钮，确认后清理该会话和资料副本、报告、图片；保留其他对话、已导出文件及模型设置。运行中先停止任务。
- 修复 iOS 中文邻接引号的粗体；设置页读取真实安装版本。
- 修复 iOS 内置网页点击、滑动导致闪退：延迟创建网页控件，保留检索和引用查看。原 GitHub Release 页面已由维护者在 iPhone 复测确认恢复正常。

安卓安装：Android 8.0 / API 26 以上。多数手机选择 `arm64-v8a.apk`；通用 APK 另含 x86_64 CLI，功能相同。沿用历史签名，可覆盖升级。两个安装包均包含此版本全部移动端更新。

iOS：源码与构建脚本已更新，0.2.5 (10) 已在维护者 iPhone 覆盖安装验证；没有发布 TestFlight 或可通用安装的 IPA。

验证：Android 175 核心、23 导航/示例、9 删除操作、23 富文本检查；200% 字体小屏和平板各 77 项 UI 断言。iOS 170 核心、82 CLI/转发、27 设置、16 阅读位置、36 共享富文本检查、6 项删除状态检查与 4 项模拟器 UI 测试通过（含网页点击、双向滚动和切换标签）。未调用付费模型，本轮网络引擎使用 fixture；真实服务商、最低系统、iPad 和安卓真机仍有验证限制。完整记录见仓库 `docs/mobile/VERIFICATION.md`。

Windows 0.1.0 预览版已补充到本页 Assets：`FrontierAgent-windows-0.1.0-x64-Setup.exe` 为安装版，`FrontierAgent-windows-0.1.0-x64.zip` 为便携版。支持 Windows 10/11 x64，需要 WSL2 和研究依赖。这两个附件与上一版发布的文件及 SHA-256 一致，本次仅补齐下载入口，Windows 尚未同步本次移动端新增功能。

Mac 0.1.1 DMG 继续从 [上一版桌面资源](https://github.com/chenyuqing/FrontierAgent/releases/tag/mobile-v0.6.1) 下载。

附 JLaTeXMath Android 0.2.0 对应源码及 SHA-256 校验文件；上游归属和许可证见仓库 NOTICE / THIRD_PARTY_NOTICES.md。
