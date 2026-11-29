#!/usr/bin/env bash
# FrontierAgent 停止脚本：关闭 screen 会话并清理残留进程
#
# 用法: ./stop.sh

set -uo pipefail

SESSION="frontier-agent"

stopped=0

session_alive() {
  local slist
  slist="$(screen -list 2>/dev/null || true)"
  case "${slist}" in
    *".${SESSION}"*) return 0 ;;
    *)               return 1 ;;
  esac
}

# 1) 关闭 screen 会话（会话内的 run-macos.sh / uv / python 一并被终止）
if session_alive; then
  echo "⏹  正在停止 screen 会话 ${SESSION} ..."
  screen -S "${SESSION}" -X quit
  stopped=1
else
  echo "ℹ️  没有找到运行中的 ${SESSION} 会话。"
fi

sleep 1

# 2) 清理可能脱离会话的残留进程
for pattern in "scripts/run-macos[.]sh" "frontier-agent --native" "frontier-agent --docker"; do
  if pgrep -f "${pattern}" >/dev/null 2>&1; then
    pkill -f "${pattern}" 2>/dev/null || true
    stopped=1
  fi
done

# 3) 确认结果（pgrep 输出先落变量，规避 pipefail 的 SIGPIPE 问题）
sleep 1
leftover="$(pgrep -fl "frontier-agent|scripts/run-macos[.]sh" 2>/dev/null || true)"
leftover="$(printf '%s' "${leftover}" | grep -v 'stop\.sh' || true)"
if [ -n "${leftover//[[:space:]]/}" ]; then
  echo "⚠️  仍有残留进程:"
  echo "${leftover}"
  echo "   可手动执行: pkill -9 -f frontier-agent"
  exit 1
fi

if [ "${stopped}" -eq 1 ]; then
  echo "✅ FrontierAgent 已完全停止。"
else
  echo "ℹ️  FrontierAgent 本来就没有在运行。"
fi
