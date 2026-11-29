"""The shared bootstrap retains its original repository API configuration check."""

from __future__ import annotations

import os
import shutil
import subprocess
from pathlib import Path

import pytest


@pytest.mark.parametrize("protocol,success", [("codex_cli", False), ("chat_completions", False)])
def test_launcher_auth_requirements(tmp_path, protocol, success):
    scripts = tmp_path / "scripts"
    scripts.mkdir()
    source = Path(__file__).resolve().parents[1] / "scripts/run-macos.sh"
    target = scripts / source.name
    shutil.copy2(source, target)
    (tmp_path / ".env").write_text(
        f'OPENAI_PROTOCOL="{protocol}"\nOPENAI_MODEL="m"\nOPENAI_API_KEY=\nOPENAI_BASE_URL=\n',
    )
    binaries = tmp_path / "bin"
    binaries.mkdir()
    for name, body in {"uname": "echo Darwin", "uv": "exit 0"}.items():
        file = binaries / name
        file.write_text("#!/bin/sh\n" + body + "\n")
        file.chmod(0o700)
    env = dict(os.environ, PATH=f"{binaries}:{os.environ['PATH']}")
    env.pop("OPENAI_PROTOCOL", None)
    result = subprocess.run(
        ["bash", str(target), "--native", "--setup-only"],
        env=env, capture_output=True, text=True, timeout=10,
    )
    assert (result.returncode == 0) is success, result.stderr
    if success:
        assert "Setup complete" in result.stdout
    else:
        assert "empty required values" in result.stderr
