"""Read trusted desktop configuration from stdin, then exec the real FA bridge.

Only the first line is consumed; subsequent JSONL commands remain on the pipe.
Secrets never appear in argv, shell scripts, or temporary configuration files.
"""
import json
import os
from pathlib import Path
import sys


def emit(kind, **body):
    print(json.dumps({"v": 1, "t": kind, **body}, ensure_ascii=True), flush=True)


def main():
    # Avoid buffered stdin prefetch: the exec'd interpreter owns the next line.
    line = bytearray()
    while True:
        part = os.read(0, 1)
        if not part or part == b"\n":
            break
        line.extend(part)
        if len(line) > 1024 * 1024:
            raise ValueError("启动配置过大")
    cfg = json.loads(line)
    repo = Path(cfg["repository"]).expanduser().resolve()
    workspace = Path(cfg["workspace"]).expanduser().resolve()
    python = repo / ".venv/bin/python"
    if not python.is_file() or not (repo / "apodex/bridge/runner.py").is_file():
        raise ValueError("请先在 WSL 中克隆 FA 并运行 uv sync --frozen，设置中填写 Linux 路径。")
    if not (repo / "frontier_agent/infra/desktop_browser_relay.py").is_file():
        raise ValueError("运行环境版本过旧，请更新到包含 Windows 桌面桥接的版本。")
    if cfg.get("probe"):
        # Import actual bridge + workflow modules, not just check file existence.
        os.chdir(repo)
        os.execv(str(python), [str(python), "-c",
            "import apodex.bridge.runner, apodex.session, workflows.stateful_react_agent; "
            "print('{\"v\":1,\"t\":\"probe\",\"ok\":true}')"])
    mode = cfg.get("mode", "react")
    if mode not in {"react", "agent_team"}:
        raise ValueError("未知研究模式")
    allowed = {"OPENAI_PROVIDER", "OPENAI_MODEL", "OPENAI_MODELS", "OPENAI_BASE_URL",
        "OPENAI_API_KEY", "OPENAI_PROTOCOL", "OPENAI_REASONING_EFFORT", "MAIN_MAX_TURNS",
        "OPENAI_MAX_TOKENS", "OPENAI_CONTEXT_WINDOW", "FRONTIER_AGENT_BROWSER",
        "FRONTIER_AGENT_BROWSER_TRANSPORT", "FRONTIER_AGENT_CODEX_BIN"}
    for key, value in cfg.get("environment", {}).items():
        if key not in allowed or not isinstance(value, str) or "\0" in value:
            raise ValueError("无效启动参数")
        os.environ[key] = value
    os.environ["PYTHONUNBUFFERED"] = "1"
    os.environ["PYTHONUTF8"] = "1"
    os.environ.pop("APODEX_IN_CONTAINER", None)
    workspace.mkdir(parents=True, exist_ok=True)
    os.chdir(repo)
    args = [str(python), "-m", "apodex", "--native", "--output-format", "jsonl",
        "--permission-mode", "ask", "--mode", mode, "--cwd", str(workspace)]
    if os.environ.get("OPENAI_MODEL"):
        args.extend(["--model", os.environ["OPENAI_MODEL"]])
    if cfg.get("resume"):
        args.extend(["--resume", cfg["resume"]])
    os.execv(str(python), args)


if __name__ == "__main__":
    try:
        main()
    except Exception as exc:
        emit("error", msg=str(exc))
        raise SystemExit(1) from None
