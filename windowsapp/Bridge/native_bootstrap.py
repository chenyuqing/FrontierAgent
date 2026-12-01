"""Start the installed FA engine in-process; retain stdin for JSONL commands."""
from __future__ import annotations

import json
import os
import subprocess
from pathlib import Path


def main() -> int:
    line = bytearray()
    while part := os.read(0, 1):
        if part == b"\n":
            break
        line.extend(part)
        if len(line) > 1024 * 1024:
            raise ValueError("启动配置过大")
    cfg = json.loads(line)
    allowed = {
        "OPENAI_PROVIDER", "OPENAI_MODEL", "OPENAI_MODELS", "OPENAI_BASE_URL",
        "OPENAI_API_KEY", "OPENAI_PROTOCOL", "OPENAI_REASONING_EFFORT",
        "MAIN_MAX_TURNS", "OPENAI_MAX_TOKENS", "OPENAI_CONTEXT_WINDOW",
        "FRONTIER_AGENT_BROWSER", "FRONTIER_AGENT_BROWSER_TRANSPORT",
        "FRONTIER_AGENT_CODEX_BIN",
    }
    for key, value in cfg.get("environment", {}).items():
        if key not in allowed or not isinstance(value, str) or "\0" in value:
            raise ValueError("无效启动参数")
        os.environ[key] = value
    workspace = Path(cfg["workspace"]).expanduser()
    if not workspace.is_absolute():
        raise ValueError("请选择 Windows 研究文件夹的完整路径")
    mode = cfg.get("mode", "react")
    if mode not in {"react", "agent_team"}:
        raise ValueError("未知研究模式")
    if cfg.get("probe"):
        import apodex.bridge.runner
        import apodex.session  # noqa: F401
        import workflows.agent_team
        import workflows.stateful_react_agent  # noqa: F401
        from frontier_agent.infra.codex_cli_client import codex_executable

        codex = subprocess.run([codex_executable(), "--version"], capture_output=True,
                               timeout=20, check=True, creationflags=0x08000000 if os.name == "nt" else 0)
        shell = os.environ.get("FRONTIER_AGENT_BASH_BIN", "")
        if shell:
            subprocess.run([shell, "--noprofile", "--norc", "-c", "exit 0"],
                           capture_output=True, timeout=10, check=True)
        print(json.dumps({"v": 1, "t": "probe", "ok": True,
                          "codex": codex.stdout.decode("utf-8", "replace").strip()}), flush=True)
        return 0
    workspace.mkdir(parents=True, exist_ok=True)
    os.chdir(workspace)
    args = ["--native", "--output-format", "jsonl", "--permission-mode", "ask",
            "--mode", mode, "--cwd", str(workspace)]
    if os.environ.get("OPENAI_MODEL"):
        args += ["--model", os.environ["OPENAI_MODEL"]]
    if cfg.get("resume"):
        args += ["--resume", cfg["resume"]]
    from apodex.cli import main as cli_main

    # Do not exec on Windows: it creates a replacement process, breaks the GUI's
    # process handle and discards any JSONL commands buffered after config.
    return cli_main(args)


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as exc:
        print(json.dumps({"v": 1, "t": "error", "msg": str(exc)}, ensure_ascii=True), flush=True)
        raise SystemExit(1) from None
