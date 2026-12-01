"""Exercise bootstrap with real pipes, actual framework imports, no model API."""
import json
import subprocess
import sys
from pathlib import Path

import pytest

ROOT = Path(__file__).resolve().parents[1]
BOOTSTRAP = ROOT / 'windowsapp/Bridge/native_bootstrap.py'


def invoke(config, extra=b''):
    return subprocess.run([sys.executable, str(BOOTSTRAP)], input=json.dumps(config).encode()+b'\n'+extra,
                          capture_output=True, timeout=35, cwd=ROOT)


def configuration(workspace, mode='react'):
    return dict(workspace=str(workspace), mode=mode, environment={
        'OPENAI_MODEL': 'fixture-model', 'OPENAI_API_KEY': 'fixture-key',
        'OPENAI_BASE_URL': 'http://127.0.0.1:1/v1', 'OPENAI_PROTOCOL': 'chat_completions',
        'FRONTIER_AGENT_BROWSER_TRANSPORT': 'desktop_pipe',
    })


def test_relative_workspace_reports_json_error(tmp_path):
    result = invoke(dict(workspace="relative/path"))
    assert result.returncode == 1
    assert json.loads(result.stdout)['t'] == 'error'


def test_reject_unapproved_environment_variable(tmp_path):
    result = invoke(dict(repository=str(ROOT), workspace=str(tmp_path), environment={'PYTHONPATH':'evil'}))
    assert result.returncode == 1
    assert '无效启动参数' in json.loads(result.stdout)['msg']


def test_actual_session_handshake_ping_and_shutdown(tmp_path):
    cfg = dict(repository=str(ROOT), workspace=str(tmp_path / 'space & 中文'),
               mode='react', environment={'OPENAI_MODEL': 'fixture-model',
               'OPENAI_API_KEY': 'fixture-key', 'OPENAI_BASE_URL': 'http://127.0.0.1:1/v1',
               'OPENAI_PROTOCOL': 'chat_completions', 'FRONTIER_AGENT_BROWSER_TRANSPORT': 'desktop_pipe'})
    # Send configuration, ping and shutdown before exec. No stdin prefetch may
    # eat the JSONL commands. No model call is requested.
    extra = b'{"t":"ping","echo":"fixture"}\n{"t":"shutdown"}\n'
    result = invoke(cfg, extra)
    assert result.returncode == 0, result.stderr.decode()[-2000:]
    events = [json.loads(line) for line in result.stdout.splitlines()]
    assert any(e['t'] == 'hello' for e in events)
    assert any(e['t'] == 'pong' and e['echo'] == 'fixture' for e in events)
    assert events[-1]['t'] == 'exit'
    assert b'fixture-key' not in result.stdout


@pytest.mark.parametrize('ensure_ascii', [True, False])
def test_large_unicode_command_keeps_pipe_alive(tmp_path, ensure_ascii):
    text = '研究资料🙂\n' * 20000
    frame = json.dumps(dict(t='ping', echo=text), ensure_ascii=ensure_ascii).encode() + b'\n'
    assert len(frame) > 65536
    result = invoke(configuration(tmp_path), frame + b'{"t":"ping","echo":"after"}\n{"t":"shutdown"}\n')
    assert result.returncode == 0, result.stderr.decode()[-2000:]
    events = [json.loads(line) for line in result.stdout.splitlines()]
    assert [e['echo'] for e in events if e['t'] == 'pong'] == [text, 'after']
    assert not any(e['t'] == 'error' for e in events)
    assert events[-1]['t'] == 'exit'


def test_oversized_command_reports_error_and_accepts_next_command(tmp_path):
    frame = b'{"t":"ping","echo":"' + b'x' * (16 * 1024 * 1024) + b'"}\n'
    result = invoke(configuration(tmp_path), frame + b'{"t":"ping","echo":"after"}\n{"t":"shutdown"}\n')
    assert result.returncode == 0, result.stderr.decode()[-2000:]
    events = [json.loads(line) for line in result.stdout.splitlines()]
    assert [e['echo'] for e in events if e['t'] == 'pong'] == ['after']
    errors = [e for e in events if e['t'] == 'error']
    assert len(errors) == 1 and 'command exceeds' in errors[0]['msg']
    assert events[-1]['t'] == 'exit'


@pytest.mark.parametrize('mode', ['react', 'agent_team'])
def test_resume_before_first_turn_preserves_mode_and_output(tmp_path, mode):
    cfg = configuration(tmp_path, mode)
    first = invoke(cfg, b'{"t":"shutdown"}\n')
    assert first.returncode == 0, first.stderr.decode()[-2000:]
    hello = next(json.loads(line) for line in first.stdout.splitlines() if json.loads(line)['t'] == 'hello')
    # Even if the global picker has since changed, resumed state is authoritative.
    cfg.update(resume=hello['session_id'], mode='agent_team' if mode == 'react' else 'react')
    resumed = invoke(cfg, b'{"t":"ping","echo":"resumed"}\n{"t":"shutdown"}\n')
    assert resumed.returncode == 0, resumed.stderr.decode()[-2000:]
    events = [json.loads(line) for line in resumed.stdout.splitlines()]
    resumed_hello = next(e for e in events if e['t'] == 'hello')
    assert resumed_hello['mode'] == mode
    assert resumed_hello['session_id'] == hello['session_id']
    assert resumed_hello['outputs_dir'] == hello['outputs_dir']
    assert any(e['t'] == 'resumed' for e in events)
    assert any(e['t'] == 'pong' and e['echo'] == 'resumed' for e in events)
