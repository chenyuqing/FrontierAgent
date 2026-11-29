#!/usr/bin/env bash
# FrontierAgent 简单启动：直接在当前终端前台运行 TUI（不用 screen）
#
# 用法:
#   ./run.sh                     # 默认 react 模式
#   ./run.sh --mode agent_team   # 多 Agent 模式
#   ./run.sh --cwd /别的项目路径  # 让 Agent 操作其他项目
#   ./run.sh --resume            # 恢复上次断掉的会话（断开后用这个接上）
#   ./run.sh --resume <会话ID>   # 直接恢复指定会话
#
# 进入界面后:
#   直接打字        = 输入任务
#   Ctrl-C         = 打断当前任务（不退出）
#   /help          = 查看全部命令
#   /quit 或 Ctrl-D = 退出程序

set -euo pipefail
cd "$(dirname "$0")"

if [ ! -f .env ]; then
  echo "❌ 缺少 .env 文件。先运行: ./scripts/run-macos.sh --setup-only" >&2
  exit 1
fi

# 参数分流：run-macos.sh 只认自己的几个选项，其余（如 --resume、-p）必须放在
# `--` 之后才能原样透传给 frontier-agent。这里自动拆，用户不用记那个 `--`。
own=()   # 给 run-macos.sh 的
fa=()    # 给 frontier-agent 的
while [ $# -gt 0 ]; do
  case "$1" in
    --mode|--cwd)
      own+=("$1"); shift
      if [ $# -gt 0 ]; then own+=("$1"); shift; fi
      ;;
    --native|--docker|--setup-only|-h|--help)
      own+=("$1"); shift
      ;;
    --)
      shift; fa+=("$@"); break
      ;;
    *)
      fa+=("$1"); shift
      ;;
  esac
done

# 前台运行，exec 让 TUI 直接接管终端（Ctrl-C / 退出都自然生效）
if [ ${#fa[@]} -eq 0 ]; then
  exec ./scripts/run-macos.sh --mode react --native ${own[@]+"${own[@]}"}
else
  exec ./scripts/run-macos.sh --mode react --native ${own[@]+"${own[@]}"} -- "${fa[@]}"
fi
