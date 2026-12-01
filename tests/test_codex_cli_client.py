"""Exercise the real subprocess boundary without credentials or network access."""

from __future__ import annotations

import asyncio
import json
import os
import sys
from pathlib import Path

import pytest

from apodex.config import ModelConfig
from apodex.llm import build_llm, publish_model_overrides
from apodex.native import prepare_native_runtime
from frontier_agent.infra.codex_cli_client import CodexCLIClient, _parse_response, _prepare_messages

TOOL = {"type": "function", "function": {
    "name": "read_file", "parameters": {"type": "object", "properties": {
        "path": {"type": "string"},
    }, "required": ["path"]},
}}


@pytest.fixture
def fake_codex(tmp_path, monkeypatch):
    config = tmp_path / "codex-home"
    config.mkdir()
    (config / "config.toml").write_text(
        'model="test-model"\n[model_providers.custom]\n'
        'experimental_bearer_token="secret-never-on-argv"\n'
        '[mcp_servers.test_server]\ncommand="unused"\n',
    )
    executable = tmp_path / "codex"
    executable.write_text(f"#!{sys.executable}\n" + '''
import json, os, sys, time
from pathlib import Path
args = sys.argv[1:]
prompt = json.loads(sys.stdin.read())
record = {"args": args, "prompt": prompt, "pid": os.getpid(),
          "home": os.environ["CODEX_HOME"], "cwd": str(Path.cwd())}
Path(os.environ["FA_TEST_RECORD"]).write_text(json.dumps(record))
if os.environ.get("FA_TEST_EVENTS"):
    with open(os.environ["FA_TEST_EVENTS"], "a") as f:
        f.write("start\\n")
time.sleep(float(os.environ.get("FA_TEST_DELAY", "0")))
if os.environ.get("FA_TEST_FAIL"):
    print("secret-never-on-argv", file=sys.stderr)
    sys.exit(2)
calls = []
content = "done"
if prompt["tools"] and prompt["conversation"][-1]["role"] != "tool":
    calls = [{"name": "read_file", "arguments_json": '{"path":"probe.txt"}'}]
    content = ""
elif prompt["conversation"][-1]["role"] == "tool":
    content = prompt["conversation"][-1]["content"]
Path(args[args.index("--output-last-message")+1]).write_text(
    json.dumps({"content": content, "tool_calls": calls}))
print(json.dumps({"type":"error","message":"reconnecting"}))
print(json.dumps({"type":"turn.completed","usage":{
    "input_tokens":100,"output_tokens":20,"cached_input_tokens":40,
    "reasoning_output_tokens":5}}))
if os.environ.get("FA_TEST_EVENTS"):
    with open(os.environ["FA_TEST_EVENTS"], "a") as f:
        f.write("end\\n")
''')
    executable.chmod(0o700)
    record = tmp_path / "record.json"
    monkeypatch.setenv("FRONTIER_AGENT_CODEX_BIN", str(executable))
    monkeypatch.setenv("FRONTIER_AGENT_CODEX_HOME", str(config))
    monkeypatch.setenv("FA_TEST_RECORD", str(record))
    return record


async def test_function_roundtrip_and_usage(fake_codex):
    client = CodexCLIClient(model="test-model", effort="xhigh", max_tokens=1024)
    messages = [{"role": "user", "content": "Read probe.txt"}]
    first = await client.chat(messages, tools=[TOOL])
    call = first.tool_calls[0]
    assert call["function"] == {"name": "read_file", "arguments": '{"path": "probe.txt"}'}
    assert first.finish_reason == "tool_calls"
    assert first.usage == {
        "prompt_tokens": 100, "completion_tokens": 20, "total_tokens": 120,
        "cached_tokens": 40, "reasoning_tokens": 5,
    }
    messages.extend([
        {"role": "assistant", "content": "", "tool_calls": first.tool_calls},
        {"role": "tool", "tool_call_id": call["id"], "content": "actual fixture"},
    ])
    final = await client.chat(messages, tools=[TOOL])
    assert final.content == "actual fixture"
    assert final.tool_calls == []


async def test_official_client_is_isolated_and_secrets_stay_off_argv(fake_codex):
    await CodexCLIClient(model="test-model", effort="xhigh").chat([
        {"role": "user", "content": "private-prompt", "duration_ms": 12},
    ])
    record = json.loads(fake_codex.read_text())
    argv = record["args"]
    assert "private-prompt" not in str(argv)
    assert "secret-never-on-argv" not in str(argv)
    assert "duration_ms" not in record["prompt"]["conversation"][0]
    assert argv[argv.index("--sandbox") + 1] == "read-only"
    assert argv[argv.index("-a") + 1] == "never"
    assert "tools.experimental_request_user_input.enabled=false" in argv
    for flag in ("--no-daemon", "--ephemeral", "features.shell_tool=false",
                 "features.hooks=false", "features.apps=false", "features.plugins=false",
                 "features.multi_agent=false", "mcp_servers.test_server.enabled=false",
                 'model_reasoning_effort="xhigh"', 'web_search="disabled"'):
        assert flag in argv
    assert not Path(record["cwd"]).exists()  # ephemeral work/prompt files cleaned up


async def test_stream_preserves_function_calls_and_terminal_usage(fake_codex):
    from frontier_agent.core.runtime.loop._streaming import _stream_llm_response

    chunks = [chunk async for chunk in CodexCLIClient(model="m").stream(
        [{"role": "user", "content": "Read"}], tools=[TOOL],
    )]
    final = chunks[-1]
    assert final.tool_call_deltas[0]["index"] == 0
    assert final.tool_call_deltas[0]["name"] == "read_file"
    assert final.usage["total_tokens"] == 120
    assert final.finish_reason == "tool_calls"

    class BoundClient:
        def stream(self, messages, timeout=None):
            return CodexCLIClient(model="m").stream(messages, tools=[TOOL], timeout=timeout)

    async def on_delta(*args, **kwargs):
        pass

    assembled = await _stream_llm_response(
        BoundClient(), [{"role": "user", "content": "Read"}], timeout=5, on_delta=on_delta,
    )
    assert assembled.tool_calls[0]["function"]["name"] == "read_file"
    assert json.loads(assembled.tool_calls[0]["function"]["arguments"]) == {"path": "probe.txt"}


@pytest.mark.parametrize("mode", ["timeout", "cancel", "close_stream"])
async def test_interruption_reaps_the_process_and_releases_admission(fake_codex, monkeypatch, mode):
    monkeypatch.setenv("FA_TEST_DELAY", "30")
    client = CodexCLIClient(model="m")
    if mode == "close_stream":
        stream = client.stream([])
        delta = await anext(stream)
        assert delta.transport_activity
        await stream.aclose()
    else:
        task = asyncio.create_task(client.chat([], timeout=0.4 if mode == "timeout" else 60))
        for _ in range(100):
            if fake_codex.exists():
                break
            await asyncio.sleep(0.01)
        if mode == "cancel":
            task.cancel()
        with pytest.raises(TimeoutError if mode == "timeout" else asyncio.CancelledError):
            await task
    record = json.loads(fake_codex.read_text())
    with pytest.raises(ProcessLookupError):
        os.kill(record["pid"], 0)
    assert not Path(record["cwd"]).exists()
    monkeypatch.setenv("FA_TEST_DELAY", "0")
    assert (await client.chat([{"role": "user", "content": "OK"}], timeout=3)).content == "done"


async def test_error_does_not_expose_stderr(fake_codex, monkeypatch):
    monkeypatch.setenv("FA_TEST_FAIL", "1")
    with pytest.raises(RuntimeError, match="code 2") as error:
        await CodexCLIClient(model="m").chat([])
    assert "secret-never-on-argv" not in str(error.value)


async def test_team_requests_are_serialized_across_clients(fake_codex, monkeypatch, tmp_path):
    events = tmp_path / "events"
    monkeypatch.setenv("FA_TEST_EVENTS", str(events))
    monkeypatch.setenv("FA_TEST_DELAY", "0.2")
    await asyncio.gather(*(
        CodexCLIClient(model="m").chat([{"role": "user", "content": "hello"}])
        for _ in range(3)
    ))
    assert events.read_text().splitlines() == ["start", "end"] * 3


@pytest.mark.parametrize("call", [
    {"name": "not_provided", "arguments_json": "{}"},
    {"name": "read_file", "arguments_json": "bad-json"},
    {"name": "read_file", "arguments_json": "[]"},
])
def test_unavailable_tools_and_malformed_arguments_are_rejected(call):
    with pytest.raises(ValueError):
        _parse_response({"content": "", "tool_calls": [call]}, [TOOL], "m")


def test_image_attachments_are_forwarded_without_mutating_history(tmp_path):
    messages = [{"role": "user", "content": [
        {"type": "image_url", "image_url": {"url": "data:image/png;base64,aGVsbG8="}},
    ]}]
    rendered, paths = _prepare_messages(messages, tmp_path)
    assert paths[0].read_bytes() == b"hello"
    assert rendered[0]["content"][0]["text"] == "[Attached image 1]"
    assert messages[0]["content"][0]["type"] == "image_url"


def test_remote_images_are_explicitly_rejected(tmp_path):
    with pytest.raises(ValueError, match="base64"):
        _prepare_messages([{"role": "user", "content": [
            {"type": "image_url", "image_url": {"url": "https://example.test/a.png"}},
        ]}], tmp_path)


def test_native_runtime_preserves_codex_config_before_home_isolation(tmp_path):
    env = {"HOME": str(tmp_path / "host")}
    prepare_native_runtime(str(tmp_path), "test-run", environ=env)
    assert env["FRONTIER_AGENT_CODEX_HOME"] == str(tmp_path / "host/.codex")
    assert env["HOME"] != str(tmp_path / "host")
    # Repeated native setup must not capture the isolated home instead.
    prepare_native_runtime(str(tmp_path), "second-run", environ=env)
    assert env["FRONTIER_AGENT_CODEX_HOME"] == str(tmp_path / "host/.codex")


def test_session_builder_and_endpoint_publishing(fake_codex):
    cfg = ModelConfig(
        model="m", api_key="", base_url=None, protocol="codex_cli", reasoning_effort="xhigh",
    )
    client = build_llm(cfg)
    assert isinstance(client, CodexCLIClient)
    assert client.effort == "xhigh"
    env = {"OPENAI_API_KEY": "old-key", "OPENAI_BASE_URL": "https://old.test"}
    publish_model_overrides(cfg, environ=env, endpoint=True)
    assert env["OPENAI_PROTOCOL"] == "codex_cli"
    assert env["OPENAI_REASONING_EFFORT"] == "xhigh"
    assert env["OPENAI_API_KEY"] == env["OPENAI_BASE_URL"] == ""


async def test_model_switch_moves_transport_and_effort_and_rolls_back_on_failure(
    fake_codex, monkeypatch, tmp_path,
):
    import apodex.profiles as profiles
    from apodex.profiles import get_profile
    from apodex.render import Renderer
    from apodex.session import TerminalSession

    monkeypatch.setattr("dotenv.load_dotenv", lambda *args, **kwargs: None)
    monkeypatch.setattr(profiles, "_CACHE", {})
    # TerminalSession publishes its run paths process-wide. Register the prior
    # values so this transport test cannot redirect later sandbox-path tests.
    for name in (
        "FRONTIER_AGENT_INPUTS_DIR", "FRONTIER_AGENT_OUTPUTS_DIR",
        "FRONTIER_AGENT_WORKSPACE_DIR", "FRONTIER_AGENT_PROJECT_DIR",
        "APODEX_HOST_OUTPUTS_DIR", "APODEX_HOST_WORKSPACE_DIR",
        "CODING_WORKSPACE_ROOT", "E2B_API_KEY",
    ):
        monkeypatch.setenv(name, os.environ.get(name, ""))
    for name in list(os.environ):
        if name.startswith("OPENAI_"):
            monkeypatch.delenv(name)
    for name, value in {
        "HOME": str(tmp_path), "OPENAI_PROVIDER": "openai", "OPENAI_MODEL": "codex-model",
        "OPENAI_PROTOCOL": "codex_cli", "OPENAI_REASONING_EFFORT": "xhigh",
        "OPENAI_API_KEY": "", "OPENAI_BASE_URL": "",
        "OPENAI_MODEL_2": "api-model", "OPENAI_BASE_URL_2": "https://example.test/v1",
        "OPENAI_API_KEY_2": "synthetic-api-key",
    }.items():
        monkeypatch.setenv(name, value)
    monkeypatch.chdir(tmp_path)
    profile = get_profile("react")
    assert profile.model_choices["codex-model"].switchable
    assert profile.model_choices["api-model"].protocol == "chat_completions"
    assert profile.model_choices["api-model"].reasoning_effort == ""
    session = TerminalSession(
        cfg=profile.model_config, cwd=str(tmp_path), renderer=Renderer(theme="mono"),
        auto_approve=True, max_turns=3, interactive=False, mode="react",
    )
    await session._slash("/model api-model")
    assert session.cfg.protocol == os.environ["OPENAI_PROTOCOL"] == "chat_completions"
    assert session.cfg.reasoning_effort == os.environ["OPENAI_REASONING_EFFORT"] == ""
    await session._slash("/model codex-model")
    assert session.cfg.protocol == os.environ["OPENAI_PROTOCOL"] == "codex_cli"
    assert session.cfg.reasoning_effort == "xhigh"
    assert os.environ["OPENAI_API_KEY"] == ""
    await session._slash("/model api-model")
    session.switch_session({
        "mode": "react", "cwd": str(tmp_path), "model_label": "codex-model",
        "model": "codex-model", "session_id": session.session_id,
    })
    assert session.cfg.protocol == "codex_cli"
    assert session.cfg.reasoning_effort == "xhigh"
    assert os.environ["OPENAI_PROTOCOL"] == "codex_cli"
    await session._slash("/model api-model")
    monkeypatch.setenv("FRONTIER_AGENT_CODEX_BIN", str(tmp_path / "missing-codex"))
    await session._slash("/model codex-model")
    assert session.cfg.model == session.model_label == "api-model"
    assert os.environ["OPENAI_PROTOCOL"] == "chat_completions"


def test_codex_preflight_requires_cli_configuration_not_an_api_key(fake_codex, monkeypatch):
    from types import SimpleNamespace

    from apodex.config import format_runtime_config_status, inspect_runtime_config

    profile = SimpleNamespace(
        name="react", provider="openai", api_key_env="OPENAI_API_KEY", model_env="OPENAI_MODEL",
        base_url_env="OPENAI_BASE_URL", tool_names=(), path="test.yaml",
    )
    cfg = ModelConfig(model="m", api_key="", base_url=None, protocol="codex_cli")
    status = inspect_runtime_config(cfg, profile=profile)
    assert status.ok
    assert "Codex configuration: configured" in format_runtime_config_status(status)
    monkeypatch.setenv("FRONTIER_AGENT_CODEX_BIN", "/nonexistent/codex")
    status = inspect_runtime_config(cfg, profile=profile)
    assert [issue.code for issue in status.errors] == ["missing_codex_cli"]
