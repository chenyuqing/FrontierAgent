"""Windows Bash execution with bounded capture and a kill-on-close process job."""
from __future__ import annotations

import codecs
import ctypes
import os
import subprocess
import sys
import tempfile
import threading
import time
from ctypes import wintypes
from pathlib import Path
from typing import Any


class ProcessJob:
    """Own descendants even when their original parent exits."""

    def __init__(self, process: subprocess.Popen) -> None:
        kernel = ctypes.WinDLL("kernel32", use_last_error=True)

        class Basic(ctypes.Structure):
            _fields_ = [
                ("process_time", ctypes.c_longlong), ("job_time", ctypes.c_longlong),
                ("flags", wintypes.DWORD), ("min_ws", ctypes.c_size_t),
                ("max_ws", ctypes.c_size_t), ("active", wintypes.DWORD),
                ("affinity", ctypes.c_size_t), ("priority", wintypes.DWORD),
                ("scheduling", wintypes.DWORD),
            ]

        class Extended(ctypes.Structure):
            _fields_ = [
                ("basic", Basic), ("io", ctypes.c_ulonglong * 6),
                ("process_memory", ctypes.c_size_t), ("job_memory", ctypes.c_size_t),
                ("peak_process", ctypes.c_size_t), ("peak_job", ctypes.c_size_t),
            ]

        kernel.CreateJobObjectW.argtypes = [ctypes.c_void_p, wintypes.LPCWSTR]
        kernel.CreateJobObjectW.restype = wintypes.HANDLE
        kernel.SetInformationJobObject.argtypes = [
            wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD,
        ]
        kernel.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
        kernel.CloseHandle.argtypes = [wintypes.HANDLE]
        self.kernel = kernel
        self.handle = kernel.CreateJobObjectW(None, None)
        limits = Extended()
        limits.basic.flags = 0x2000
        if not self.handle or not kernel.SetInformationJobObject(
            self.handle, 9, ctypes.byref(limits), ctypes.sizeof(limits),
        ) or not kernel.AssignProcessToJobObject(self.handle, int(process._handle)):
            error = ctypes.get_last_error()
            self.close()
            process.kill()
            process.wait()
            raise ctypes.WinError(error)

    def close(self) -> None:
        if self.handle:
            self.kernel.CloseHandle(self.handle)
            self.handle = None


def run_windows_shell(
    command: str, cwd: str, timeout: float, *, input: str | None = None,
    env: dict[str, str] | None = None,
) -> Any:
    from plugins.tools._sandbox import _CappedSink, _CommandResult, _output_cap_bytes

    shell = os.environ.get("FRONTIER_AGENT_BASH_BIN", "")
    if not shell or not Path(shell).is_file():
        raise RuntimeError("Bundled Bash is missing; reinstall the complete Windows package.")
    child_env = dict(os.environ if env is None else env)
    for key in ("HOME", "TMPDIR", "WORKSPACE_DIR", "OUTPUT_DIR", "INPUT_DIR"):
        if key in child_env:
            child_env[key] = child_env[key].replace("\\", "/")
    child_env["MSYS2_ARG_CONV_EXCL"] = "*"
    child_env["MSYS_NO_PATHCONV"] = "1"
    # Wait for job assignment before starting any model-authored process.
    gate = "import os,subprocess,sys; os.read(0,1); sys.exit(subprocess.call(sys.argv[1:]))"
    # Bundled reader/writer commands can exceed CreateProcess's 32K argv limit.
    with tempfile.NamedTemporaryFile(mode="w", encoding="utf-8", newline="\n",
                                     suffix=".sh", delete=False) as script:
        script.write(command)
    try:
        proc = subprocess.Popen(
            [sys.executable, "-s", "-c", gate, shell, "--noprofile", "--norc",
             Path(script.name).as_posix()],
            cwd=cwd, env=child_env, stdin=subprocess.PIPE, stdout=subprocess.PIPE,
            stderr=subprocess.PIPE, creationflags=subprocess.CREATE_NO_WINDOW,
        )
        job = ProcessJob(proc)
    except BaseException:
        Path(script.name).unlink(missing_ok=True)
        raise
    sinks = [_CappedSink(_output_cap_bytes()), _CappedSink(_output_cap_bytes())]
    errors: list[BaseException] = []

    def read(stream: Any, sink: Any) -> None:
        decoder = codecs.getincrementaldecoder("utf-8")("replace")
        try:
            while block := stream.read1(65536):
                sink.feed(decoder.decode(block))
            sink.feed(decoder.decode(b"", final=True))
        except OSError as exc:
            errors.append(exc)

    def write() -> None:
        try:
            assert proc.stdin is not None
            proc.stdin.write(b"\n" + (input or "").encode("utf-8"))
            proc.stdin.close()
        except OSError:
            pass

    threads = [
        threading.Thread(target=read, args=(proc.stdout, sinks[0]), daemon=True),
        threading.Thread(target=read, args=(proc.stderr, sinks[1]), daemon=True),
        threading.Thread(target=write, daemon=True),
    ]
    deadline = time.monotonic() + timeout
    for thread in threads:
        thread.start()
    try:
        proc.wait(timeout=max(0.01, deadline - time.monotonic()))
        job.close()
        for thread in threads:
            thread.join(timeout=max(0.01, deadline - time.monotonic()))
        if any(thread.is_alive() for thread in threads):
            raise TimeoutError(f"Command timed out after {timeout}s")
        if errors:
            raise errors[0]
        return _CommandResult(stdout=sinks[0].value(), stderr=sinks[1].value(),
                              exit_code=proc.returncode or 0)
    except subprocess.TimeoutExpired as exc:
        raise TimeoutError(f"Command timed out after {timeout}s") from exc
    finally:
        job.close()
        proc.wait(timeout=5)
        for thread in threads:
            thread.join(timeout=5)
        for stream in (proc.stdin, proc.stdout, proc.stderr):
            if stream is not None and not stream.closed:
                stream.close()
        Path(script.name).unlink(missing_ok=True)
