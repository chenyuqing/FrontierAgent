#!/usr/bin/env python3
"""Explicit real-provider smoke test on a dedicated emulator.

Reads the current desktop CLI provider. Sends the credential only through an
adb-forwarded loopback socket into instrumentation memory, never into an APK,
command argument, test log, or Android settings. Requires installed test APK.
"""
from __future__ import annotations

import argparse
import json
import os
import socket
import subprocess
import threading
import time
import tomllib
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--sdk", type=Path, required=True)
    parser.add_argument("--device", required=True)
    parser.add_argument("--codex-home", type=Path, default=Path.home() / ".codex")
    parser.add_argument("--output", type=Path)
    mode = parser.add_mutually_exclusive_group()
    mode.add_argument("--documents", action="store_true", help="Run document research and a follow-up revision")
    mode.add_argument("--research", action="store_true", help="Run a natural deep-research task through the app")
    args = parser.parse_args()
    if not args.device.startswith("emulator-"):
        parser.error("Use a dedicated test emulator")
    config = tomllib.loads((args.codex_home / "config.toml").read_text())
    provider = config.get("model_providers", {}).get(config.get("model_provider"), {})
    key = provider.get("experimental_bearer_token") or os.environ.get(provider.get("env_key", ""))
    if not key:
        auth = args.codex_home / "auth.json"
        key = json.loads(auth.read_text()).get("OPENAI_API_KEY") if auth.exists() else None
    if not key or not provider.get("base_url"):
        parser.error("Current CLI provider does not expose an API-key configuration for this test")
    payload = json.dumps({"base_url": provider["base_url"], "key": key, "model": config["model"],
                          "effort": config.get("model_reasoning_effort", "")}).encode() + b"\n"
    adb = [str(args.sdk.resolve() / "platform-tools/adb"), "-s", args.device]
    port = subprocess.check_output([*adb, "forward", "tcp:0", "tcp:46783"], text=True).strip()
    proc = None
    transcript: list[str] = []
    ready = threading.Event()
    try:
        runner = "DocumentSmoke" if args.documents else "ResearchSmoke" if args.research else "CodexSmoke"
        proc = subprocess.Popen([*adb, "shell", "am", "instrument", "-w", f"ai.frontier.mobile.test/ai.frontier.mobile.{runner}"],
                                stdout=subprocess.PIPE, stderr=subprocess.STDOUT, text=True)
        def read() -> None:
            for line in proc.stdout:
                # Defense in depth: no raw credential can enter host logs.
                line = line.replace(key, "[REDACTED]")
                transcript.append(line)
                print(line, end="", flush=True)
                if "INSTRUMENTATION_STATUS_CODE: 1" in line:
                    ready.set()
        reader = threading.Thread(target=read, daemon=True)
        reader.start()
        deadline = time.monotonic() + 60
        while not ready.wait(0.2):
            if proc.poll() is not None or time.monotonic() > deadline:
                raise RuntimeError("Android CLI failed its native startup check")
        for attempt in range(30):
            try:
                with socket.create_connection(("127.0.0.1", int(port)), timeout=3) as channel:
                    channel.sendall(payload)
                break
            except (ConnectionError, OSError):
                if attempt == 29:
                    raise RuntimeError("Test credential channel unavailable") from None
                time.sleep(0.2)
        proc.wait(timeout=1500 if args.documents else 1200 if args.research else 720)
        reader.join(timeout=5)
        passed = "PASS: natural document research and revision completed" if args.documents else "PASS: natural question completed deep research" if args.research else "PASS: official CLI launched inside Android app"
        if passed not in "".join(transcript):
            raise RuntimeError("Real Android CLI test failed")
    finally:
        if proc is not None and proc.poll() is None:
            subprocess.run([*adb, "shell", "am", "force-stop", "ai.frontier.mobile"], stdout=subprocess.DEVNULL)
            proc.kill()
        subprocess.run([*adb, "forward", "--remove", f"tcp:{port}"], check=False)
        if args.output:
            args.output.parent.mkdir(parents=True, exist_ok=True)
            args.output.write_text("".join(transcript))


if __name__ == "__main__":
    main()
