#!/usr/bin/env bash
# FrontierAgent 的 Codex 专用入口；不会修改 .env 或 run.sh。
#
# 用法：
#   ./run-codex.sh
#   ./run-codex.sh --mode agent_team
#   ./run-codex.sh --cwd /别的项目路径
#   ./run-codex.sh --resume <会话ID>
#   ./run-codex.sh -p "读取项目并总结"
#
# 默认使用已验证的 gpt-6-astra / xhigh，认证沿用本机官方 Codex CLI。
# 可用 FRONTIER_AGENT_CODEX_MODEL / FRONTIER_AGENT_CODEX_EFFORT 覆盖默认值。

set -euo pipefail
cd "$(dirname "$0")"

own=()
fa=()
while [ "$#" -gt 0 ]; do
  case "$1" in
    --mode|--cwd)
      [ "$#" -ge 2 ] || { printf 'error: %s requires a value\n' "$1" >&2; exit 2; }
      own+=("$1" "$2"); shift 2
      ;;
    --native|--setup-only)
      own+=("$1"); shift
      ;;
    --docker)
      printf 'error: run-codex.sh uses the local Codex CLI and requires native mode.\n' >&2
      exit 2
      ;;
    -h|--help)
      printf '%s\n' \
        'Usage: ./run-codex.sh [--mode react|agent_team] [--cwd PATH] [FRONTIER_AGENT_ARGS...]' \
        'Start FA with the local official Codex CLI (default: gpt-6-astra / xhigh).' \
        'Supports --resume, --model, --setup-only, and -p "TASK".' \
        'Optional: FRONTIER_AGENT_CODEX_MODEL, FRONTIER_AGENT_CODEX_EFFORT.'
      exit 0
      ;;
    --)
      shift; fa+=("$@"); break
      ;;
    *)
      fa+=("$1"); shift
      ;;
  esac
done

if [ ! -f .env ]; then
  printf 'error: .env is missing; run ./scripts/run-macos.sh --setup-only first.\n' >&2
  exit 1
fi

# Child-process settings override the repository defaults only for this launch.
# The shared bootstrap still validates the original .env and prepares dependencies.
export OPENAI_PROTOCOL=codex_cli
export OPENAI_MODEL="${FRONTIER_AGENT_CODEX_MODEL:-gpt-6-astra}"
export OPENAI_REASONING_EFFORT="${FRONTIER_AGENT_CODEX_EFFORT:-xhigh}"
export OPENAI_PROVIDER=openai
export OPENAI_API_KEY=
export OPENAI_BASE_URL=

if [ ${#fa[@]} -eq 0 ]; then
  exec ./scripts/run-macos.sh --mode react --native ${own[@]+"${own[@]}"}
else
  exec ./scripts/run-macos.sh --mode react --native ${own[@]+"${own[@]}"} -- "${fa[@]}"
fi
