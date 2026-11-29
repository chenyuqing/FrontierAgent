"""Exercise bootstrap with real pipes, actual framework imports, no model API."""
import json
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
BOOTSTRAP = ROOT / 'windowsapp/Bridge/wsl_bootstrap.py'


def invoke(config, extra=b''):
    return subprocess.run([sys.executable, str(BOOTSTRAP)], input=json.dumps(config).encode()+b'\n'+extra,
                          capture_output=True, timeout=35, cwd=ROOT)


def test_actual_framework_probe(tmp_path):
    result = invoke(dict(repository=str(ROOT), workspace=str(tmp_path), probe=True))
    assert result.returncode == 0, result.stderr.decode()
    assert json.loads(result.stdout)['ok'] is True


def test_missing_environment_reports_json_error(tmp_path):
    result = invoke(dict(repository=str(tmp_path), workspace=str(tmp_path), probe=True))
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
