"""Run with the installed embedded Python, outside the source checkout."""
from __future__ import annotations

import asyncio
import json
import os
import shlex
import sys
import tempfile
import time
from pathlib import Path


async def main() -> None:
    from apodex.native import prepare_native_runtime
    from apodex.session import TerminalSession
    from plugins.tools._create_file import writer_src
    from plugins.tools._deliverable_policy import _canonical_output_path, _runtime_output_path
    from plugins.tools._doc_reader import reader_src
    from plugins.tools._download_runner import _download_lock
    from plugins.tools._filesystem_state import state_from_environment
    from plugins.tools._sandbox import CurrentSandbox, resolve_runtime_path

    assert sys.platform == "win32"
    with tempfile.TemporaryDirectory(prefix="FA 中文 & % ! ") as folder:
        root = Path(folder)
        prepare_native_runtime(str(root), "windows-smoke")
        assert not os.environ["APODEX_WORKSPACE_LINK"]
        scratch = Path(os.environ["FRONTIER_AGENT_WORKSPACE_DIR"])
        sandbox = CurrentSandbox(scratch)
        result = sandbox.commands.run(
            "python3 - <<'PY'\nimport sys,os,json; import openpyxl,docx,pptx,pypdf\n"
            "print(json.dumps({'python':sys.executable,'key':os.getenv('OPENAI_API_KEY')}))\nPY",
            timeout=30,
        )
        assert result.exit_code == 0, result.stderr
        data = json.loads(result.stdout)
        assert Path(data["python"]).parent == Path(sys.executable).parent
        assert data["key"] is None
        result = sandbox.commands.run("printf '中文\\n'; git --version; rg --version", timeout=10)
        assert result.exit_code == 0 and "中文" in result.stdout, result
        assert resolve_runtime_path("/outputs/report.docx") == str(Path(os.environ["FRONTIER_AGENT_OUTPUTS_DIR"]) / "report.docx")
        report = Path(os.environ["FRONTIER_AGENT_OUTPUTS_DIR"]) / "报告.docx"
        assert _canonical_output_path(str(report)) == "/outputs/报告.docx"
        assert Path(_runtime_output_path("/outputs/报告.docx")) == report
        state = state_from_environment()
        assert state.write_error(str(Path(state.inputs) / "x")) is not None
        with _download_lock(scratch):
            pass
        for filename, operations, sentinel in [
            ("报告.docx", [{"create": {"blocks": [{"type": "paragraph", "text": "DOCX_SENTINEL"}]}}], "DOCX_SENTINEL"),
            ("表格.xlsx", [{"create": {"sheets": [{"name": "Data", "headers": ["Name"], "rows": [["XLSX_SENTINEL"]]}]}}], "XLSX_SENTINEL"),
            ("演示.pptx", [{"create": {"slides": [{"layout": "title", "title": "PPTX_SENTINEL"}]}}], "PPTX_SENTINEL"),
        ]:
            target = scratch / filename
            command = "python3 - " + shlex.quote(target.as_posix()) + " " + shlex.quote(json.dumps(operations))
            result = sandbox.commands.run(command, input=writer_src(), timeout=45)
            assert result.exit_code == 0 and target.exists(), result
            result = sandbox.commands.run("python3 - " + shlex.quote(target.as_posix()) + " 20000",
                                          input=reader_src(), timeout=45)
            assert result.exit_code == 0 and sentinel in result.stdout, result
        from plugins.tools.create_file import create_file
        from plugins.tools.read_file import read_file
        receipt = await create_file.ainvoke({
            "path": "/outputs/tool-report.docx",
            "ops": [{"create": {"blocks": [{"type": "paragraph", "text": "FILE_TOOL_OK"}]}}],
        })
        assert (Path(os.environ["FRONTIER_AGENT_OUTPUTS_DIR"]) / "tool-report.docx").is_file(), receipt
        text = await read_file.ainvoke({"path": "/outputs/tool-report.docx"})
        assert "FILE_TOOL_OK" in text, text
        # Capture is bounded before buffering; a tail marker must survive.
        from frontier_agent.infra.config import get_config
        get_config().sandbox_output_cap_kb = 8
        result = sandbox.commands.run("python3 -c \"print('x'*1000000);print('END_MARKER')\"", timeout=10)
        assert len(result.stdout) < 10000 and "END_MARKER" in result.stdout, (result.exit_code, len(result.stdout), result.stderr)
        # A timeout must reap grandchildren, including those that inherit pipes.
        marker = scratch / "orphan.txt"
        payload = "import time,pathlib;time.sleep(3);pathlib.Path(" + repr(str(marker)) + ").write_text('leaked')"
        command = "python3 -c " + shlex.quote(payload) + " & wait"
        before = time.monotonic()
        try:
            sandbox.commands.run(command, timeout=0.5)
            raise AssertionError("Timeout was ignored")
        except TimeoutError:
            pass
        assert time.monotonic() - before < 4
        await asyncio.sleep(3)
        assert not marker.exists(), "Timed-out grandchild survived"
        TerminalSession._activate_session_workspace("windows-second", str(root))
        assert Path(os.environ["FRONTIER_AGENT_WORKSPACE_DIR"]).name == "workspace"
        assert "windows-second" in os.environ["FRONTIER_AGENT_WORKSPACE_DIR"]
        assert not scratch.is_symlink()
        print("PASS: Windows native shell, clean env, UTF-8 paths, Office roundtrip, path aliases, locks, bounded output, process cleanup and session switch")


if __name__ == "__main__":
    asyncio.run(main())
