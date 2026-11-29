# 衍生版本改动与来源

记录日期：2026-11-29。上游为 [ApodexAI/FrontierAgent](https://github.com/ApodexAI/FrontierAgent)。
根目录 LICENSE 与上游 Apache-2.0 保持一致，原有版权、作者归属和第三方许可继续保留。

## Git 历史恢复

本次公开时的本地目录没有 `.git`。对比上游提交树后，选择与本地文件最接近的
`e4cb2397109c957a2f99c3a5d850b9fc479dbef6` 作为本分支祖先，保留它及之前的上游提交。
这不意味着恢复了此前所有本地提交，也不意味着已合入上游最新完整代码。
DEVLOG 中的历史本地提交编号仅是当时的开发记录，不保证在这个重建仓库中可解析。
本地已有后续择取修复的经过见 DEVLOG 2026-11-26；此次以源码快照提交。

## 主要新增

- `androidapp/`：独立运行的原生 Android 应用、研究引擎、浏览器/文件工具、Codex CLI、构建与测试。
- `iosapp/`：原生 SwiftUI、相同研究流程、多模型组、生图、重试、内嵌 CLI 及原生转发。
- `macapp/`、`apodex/bridge/`：原生 macOS 客户端与结构化桌面桥接。
- `windowsapp/`：原生 WPF 界面、WSL2 研究引擎桥接、Windows ego-browser 转发、DPAPI 与安装程序。
- `shared/FrontierRichText/`：iOS / macOS 共用原生 Markdown 和数学渲染；Android / Windows 使用平台原生数学组件。
- `frontier_agent/infra/codex_cli_client.py`、`run-codex.sh`：桌面官方 CLI 接入与独立启动入口。
- `plugins/tools/ego_browser.py`：桌面资料检索浏览器适配。
- `docs/mobile/`、NOTICE、第三方许可清单：对外开发状态、验证范围、截图及归属说明。

## 修改过的上游文件

以下为初次公开快照相对上述祖先的修改范围；新增文件以目录说明和首次提交为准。
逐项原因与历史日期见 DEVLOG，后续改动以 Git 提交记录为准。

- `.env.example`
- `.github/workflows/ci.yml`
- `.github/workflows/docker-publish.yml`
- `.github/workflows/frontierchallenge-pages.yml`
- `.github/workflows/star-history.yml`
- `.gitignore`
- `CONTRIBUTING.md`
- `README.md`
- `SECURITY.md`
- `apodex/README.md`
- `apodex/agent_tools.py`
- `apodex/cli.py`
- `apodex/config.py`
- `apodex/llm.py`
- `apodex/local_tools.py`
- `apodex/native.py`
- `apodex/permissions.py`
- `apodex/profiles/__init__.py`
- `apodex/profiles/agent_team.yaml`
- `apodex/profiles/react.yaml`
- `apodex/session.py`
- `apodex/task_runner.py`
- `apodex/tests/conftest.py`
- `apodex/tests/test_changes.py`
- `apodex/tests/test_cli_overrides.py`
- `apodex/tests/test_features.py`
- `apodex/tests/test_profiles.py`
- `apodex/tests/test_tui.py`
- `apodex/tui/app.py`
- `apodex/tui/screens.py`
- `apodex/userenv.py`
- `docs/framework.md`
- `docs/install/macos.zh-CN.md`
- `docs/install/tui-endpoint-quickstart.md`
- `docs/install/tui-endpoint-quickstart.zh-CN.md`
- `docs/tui-user-guide.zh-CN.md`
- `frontier_agent/infra/config.py`
- `frontier_agent/infra/llm/aux_builder.py`
- `frontier_agent/infra/llm_adapter.py`
- `frontier_agent/infra/openai_client.py`
- `frontier_agent/infra/protocol_client.py`
- `frontier_agent/infra/summary_llm.py`
- `plugins/tools/__init__.py`
- `plugins/tools/_bash_policy.py`
- `plugins/tools/_reader_core.py`
- `plugins/tools/_reader_pdf.py`
- `plugins/tools/meta.py`
- `plugins/tools/view_image.py`
- `tests/test_document_bundles.py`
- `tests/test_stateful_workflow.py`
- `tests/test_tool_registry.py`
- `uv.lock`
- `workflows/agent_team/__init__.py`
- `workflows/agent_team/nodes/main_agent.py`
- `workflows/agent_team/profile.py`
- `workflows/agent_team/profiles/tui.yaml`
- `workflows/agent_team/prompts.py`
- `workflows/agent_team/subagent_runtime.py`
- `workflows/stateful_react_agent/__init__.py`
- `workflows/stateful_react_agent/_runtime.py`
- `workflows/stateful_react_agent/nodes/main_agent.py`
- `workflows/stateful_react_agent/profile.py`
- `workflows/stateful_react_agent/profiles/tui.yaml`
- `workflows/stateful_react_agent/prompts.py`

## 发布边界

保留上游发布记录在 CHANGELOG.md、原始 README 在 README.upstream.md。
上游 Docker/Pages/星标自动发布作业限制在上游仓库运行；桌面全量 CI 改为手动触发，
本分支自动执行移动端核心检查。安装包、构建缓存、运行时下载、签名、个人配置及会话不会提交。
初次公开时更新了本分支 README、贡献说明、安全报告入口；没有宣称上游对本分支提供支持。
