#!/usr/bin/env bash
# FrontierAgent 启动脚本：在 screen 会话中后台运行 TUI
#
# 用法:
#   ./start.sh                     # 后台启动（默认 react 模式）
#   ./start.sh --mode agent_team   # 自定义参数原样传给 run-macos.sh
#   ./start.sh --cwd /其他项目路径  # 让 Agent 操作其他项目
#
# 启动后:
#   screen -r frontier-agent       # 进入交互界面
#   Ctrl+A 然后按 D                # 退回终端（Agent 继续后台运行）
#   ./stop.sh                      # 停止

set -euo pipefail
cd "$(dirname "$0")"

SESSION="frontier-agent"

# 会话是否存在（先取输出再匹配，避免 pipefail + grep -q 提前退出触发 SIGPIPE 误判）
session_alive() {
  local slist
  slist="$(screen -list 2>/dev/null || true)"
  case "${slist}" in
    *".${SESSION}"*) return 0 ;;
    *)               return 1 ;;
  esac
}

# 已在运行则直接提示
if session_alive; then
  echo "ℹ️  FrontierAgent 已在运行。"
  echo "   进入控制台: screen -r ${SESSION}"
  echo "   停止:       ./stop.sh"
  exit 0
fi

# 检查 .env
if [ ! -f .env ]; then
  echo "❌ 错误: 缺少 .env 文件。先运行: ./scripts/run-macos.sh --setup-only" >&2
  exit 1
fi

missing="$(awk -F= '
  /^(OPENAI_API_KEY|OPENAI_BASE_URL|OPENAI_MODEL)=/ {
    v = $2
    gsub(/^[ \t]+|[ \t\r]+$/, "", v)
    if (v == "") printf "%s ", $1
  }
' .env)"
if [ -n "${missing// }" ]; then
  echo "❌ 错误: .env 中必填项为空: ${missing}" >&2
  echo "   编辑 .env 补全后重试。" >&2
  exit 1
fi

# 运行时选择: 默认 native；导出 FRONTIER_AGENT_RUNTIME=docker 可切换容器边界
runtime_flag="--native"
if [ "${FRONTIER_AGENT_RUNTIME:-native}" = "docker" ]; then
  runtime_flag="--docker"
fi

# 无参数时默认 react 模式；有参数则完全由调用方决定
if [ "$#" -eq 0 ]; then
  set -- --mode react
fi

echo "🚀 启动 FrontierAgent（screen 会话: ${SESSION}）..."
# screen 内补齐 TERM，保证 Textual TUI 在任意调用环境下都能初始化
screen -dmS "${SESSION}" env TERM="${TERM:-xterm-256color}" ./scripts/run-macos.sh "${runtime_flag}" "$@"

sleep 3
if session_alive; then
  echo "✅ 已启动。"
  echo "   进入控制台: screen -r ${SESSION}    （退出到后台按 Ctrl+A 再按 D）"
  echo "   停止:       ./stop.sh"
else
  echo "❌ 启动失败。请前台直跑排查错误:" >&2
  echo "   ./scripts/run-macos.sh ${runtime_flag} $*" >&2
  exit 1
fi
