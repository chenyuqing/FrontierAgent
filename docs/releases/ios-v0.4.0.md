# FA iOS 0.4.0（16）

本版适用于 iPhone 和 iPad，最低支持 iOS / iPadOS 17。GitHub 提供源码，可用 Xcode 和自己的开发团队签名安装。[构建与安装说明](https://github.com/chenyuqing/FrontierAgent/blob/ios-v0.4.0/iosapp/README.md)

- 研究中断后，应用先恢复这一组工具的执行结果，再继续请求模型。已写入的文件可核对内容，无法确认的远端生图会提示检查服务商记录。
- Chat Completions 和 Responses 支持流式回答。等待时可以输入下一条草稿，也可以打开原网页核对来源，iPad 支持并排阅读。
- 研究历史改为先加载摘要，支持搜索、按状态筛选和重命名。草稿独立保存。
- 批量导入会显示逐文件进度，PDF 显示页进度，可取消或只重试未完成的文件。长报告导出 PDF 时可查看进度并取消。
- 首次使用可从首页配置并主动测试模型。内置 Codex 的设置页可查看运行耗时、内存和系统温度状态。

已在 iPhone 12 从 0.3.1（15）覆盖安装并启动 0.4.0（16）。380 项宿主检查通过，iPhone 和 iPad 模拟器验证了中断恢复、草稿、来源阅读及历史操作。[完整验证记录](https://github.com/chenyuqing/FrontierAgent/blob/ios-v0.4.0/docs/mobile/IOS_OPTIMIZATION_PLAN.md)

其他平台可从已有发布页下载安装包。[Android 和 macOS](https://github.com/chenyuqing/FrontierAgent/releases/tag/ios-v0.3.1) · [Windows 0.2.1 预览版](https://github.com/chenyuqing/FrontierAgent/releases/tag/windows-v0.2.1)
