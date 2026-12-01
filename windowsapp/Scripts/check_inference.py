"""Exercise installed FA and official Codex against local HTTP fixtures."""
from __future__ import annotations

import argparse
import asyncio
import importlib.util
import json
import os
import queue
import subprocess
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def check_fa(app: Path, folder: Path) -> None:
    # Load only the HTTP fixture from source. The launched bridge imports FA from
    # the embedded interpreter's site-packages, with no checkout on PYTHONPATH.
    spec = importlib.util.spec_from_file_location("fa_mock_http", ROOT / "deploy/huggingface/mock_llm.py")
    assert spec and spec.loader
    fixture = importlib.util.module_from_spec(spec)
    sys.modules[spec.name] = fixture
    spec.loader.exec_module(fixture)
    for mode in ("react", "agent_team"):
        script = [fixture.tool_call_turn("bash", {"command": "python3 -c \"print('WINDOWS_TOOL_OK')\""}),
                  fixture.text_turn("WINDOWS_RESEARCH_OK")]
        with fixture.MockLLMServer(script=script) as server:
            env = dict(os.environ)
            env.pop("PYTHONPATH", None)
            env["FRONTIER_AGENT_CODEX_BIN"] = str(app / "Runtime/codex/bin/codex.exe")
            proc = subprocess.Popen(
                [sys.executable, "-s", str(app / "Bridge/native_bootstrap.py")],
                stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
                cwd=folder, env=env, text=True, encoding="utf-8",
            )
            events: queue.Queue[dict] = queue.Queue()
            diagnostics: list[str] = []

            def read(proc: subprocess.Popen[str] = proc, events: queue.Queue[dict] = events) -> None:
                assert proc.stdout
                for line in proc.stdout:
                    try:
                        events.put(json.loads(line))
                    except ValueError:
                        events.put({"t": "error", "msg": line})

            def errors(proc: subprocess.Popen[str] = proc, diagnostics: list[str] = diagnostics) -> None:
                assert proc.stderr
                diagnostics.extend(proc.stderr.readlines())

            def send(value: dict, proc: subprocess.Popen[str] = proc) -> None:
                assert proc.stdin
                proc.stdin.write(json.dumps(value) + "\n")
                proc.stdin.flush()

            threading.Thread(target=read, daemon=True).start()
            threading.Thread(target=errors, daemon=True).start()
            config = {
                "workspace": str(folder / mode), "mode": mode,
                "environment": {
                    "OPENAI_PROTOCOL": "chat_completions", "OPENAI_MODEL": server.model,
                    "OPENAI_BASE_URL": server.base_url, "OPENAI_API_KEY": "fixture-only",
                    "FRONTIER_AGENT_BROWSER": "builtin",
                },
            }
            seen: list[dict] = []
            try:
                send(config)
                send({"t": "task", "text": "Run the local Python check and report its result."})
                deadline = time.monotonic() + 90
                while time.monotonic() < deadline:
                    try:
                        event = events.get(timeout=1)
                    except queue.Empty:
                        if proc.poll() is not None:
                            raise AssertionError("Bridge exited: " + "".join(diagnostics)[-4000:]) from None
                        continue
                    seen.append(event)
                    if event["t"] == "approval_request":
                        send({"t": "approval_response", "id": event["id"], "approved": True})
                    if event["t"] == "task_end":
                        break
                else:
                    raise AssertionError("Research timed out: " + json.dumps(seen[-8:]))
                transcript = json.dumps(seen)
                assert "WINDOWS_TOOL_OK" in transcript and "WINDOWS_RESEARCH_OK" in transcript, transcript[-6000:]
                assert not any(e["t"] in {"error", "llm_failure"} for e in seen), transcript[-6000:]
                assert server.calls >= 2
                send({"t": "shutdown"})
                assert proc.stdin
                proc.stdin.close()
                assert proc.wait(timeout=15) == 0
                print(f"PASS: installed {mode} inference, tool execution, result and shutdown")
            finally:
                if proc.poll() is None:
                    if os.name == "nt":
                        subprocess.run(["taskkill", "/PID", str(proc.pid), "/T", "/F"], capture_output=True)
                    else:
                        proc.kill()
                    proc.wait(timeout=10)


async def check_codex(app: Path, folder: Path) -> None:
    from frontier_agent.infra.codex_cli_client import CodexCLIClient

    seen: list[dict] = []

    class Responses(BaseHTTPRequestHandler):
        def log_message(self, *_args: object) -> None:
            pass

        def do_POST(self) -> None:
            seen.append(json.loads(self.rfile.read(int(self.headers["Content-Length"]))))
            content = json.dumps({"content": "WINDOWS_CODEX_OK", "tool_calls": []})
            item = {"type": "message", "id": "msg_fixture", "status": "completed",
                    "role": "assistant", "content": [{"type": "output_text", "text": content, "annotations": []}]}
            response = {"id": "resp_fixture", "object": "response", "created_at": int(time.time()),
                        "status": "completed", "model": "gpt-5", "output": [item],
                        "usage": {"input_tokens": 10, "output_tokens": 5, "total_tokens": 15,
                                  "input_tokens_details": {"cached_tokens": 0},
                                  "output_tokens_details": {"reasoning_tokens": 0}}}
            frames = [
                {"type": "response.created", "response": {**response, "status": "in_progress", "output": []}},
                {"type": "response.output_item.added", "output_index": 0, "item": {**item, "content": []}},
                {"type": "response.output_text.delta", "item_id": item["id"], "output_index": 0,
                 "content_index": 0, "delta": content},
                {"type": "response.output_item.done", "output_index": 0, "item": item},
                {"type": "response.completed", "response": response},
            ]
            body = "".join(f"event: {f['type']}\ndata: {json.dumps(f)}\n\n" for f in frames).encode()
            self.send_response(200)
            self.send_header("Content-Type", "text/event-stream")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

    server = ThreadingHTTPServer(("127.0.0.1", 0), Responses)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    home = folder / "fixture-codex-home"
    home.mkdir()
    (home / "config.toml").write_text(
        'model_provider="fixture"\nmodel="gpt-5"\n[model_providers.fixture]\n'
        f'name="Local fixture"\nbase_url="http://127.0.0.1:{server.server_port}/v1"\n'
        'wire_api="responses"\nrequires_openai_auth=false\n', encoding="utf-8",
    )
    os.environ["FRONTIER_AGENT_CODEX_BIN"] = str(app / "Runtime/codex/bin/codex.exe")
    os.environ["FRONTIER_AGENT_CODEX_HOME"] = str(home)
    try:
        response = await CodexCLIClient(model="gpt-5").chat(
            [{"role": "user", "content": "Return the test result."}], timeout=60,
        )
        assert response.content == "WINDOWS_CODEX_OK" and seen
        assert all(not payload.get("tools") for payload in seen), str([payload.get("tools") for payload in seen])
        print("PASS: official bundled Windows Codex executed a Responses request via FA")
    finally:
        server.shutdown()
        server.server_close()


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--app-dir", required=True, type=Path)
    parser.add_argument("--fa-only", action="store_true")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory(prefix="FA inference 中文 ") as folder:
        check_fa(args.app_dir.resolve(), Path(folder))
        if not args.fa_only:
            asyncio.run(check_codex(args.app_dir.resolve(), Path(folder)))


if __name__ == "__main__":
    main()
