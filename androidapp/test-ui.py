#!/usr/bin/env python3
"""Adaptive UI checks on a dedicated Android 15 emulator; restores display settings.

Install the app and test APK (test-device.py --build-only) first. No model calls.
The instrumentation creates synthetic sessions and captures screenshots.
"""
import argparse
import json
import subprocess
import shutil
import time
from pathlib import Path

CASES = [
    ("phone", "1080x2400", "420", "1.0"),
    ("small-font-150", "720x1280", "360", "1.5"),
    ("small-font-200", "720x1280", "360", "2.0"),
    ("landscape", "1280x720", "360", "1.0"),
    ("landscape-font-150", "1280x720", "360", "1.5"),
    ("tablet", "1600x2560", "320", "1.0"),
    ("tablet-landscape", "2560x1600", "320", "1.0"),
    ("compact-window", "840x1200", "320", "1.3"),
]


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--sdk", required=True)
    p.add_argument("--device", required=True)
    p.add_argument("--output", default=".apodex/android-build/ui-0.5.0")
    p.add_argument("--case", choices=[c[0] for c in CASES])
    args = p.parse_args()
    if not args.device.startswith("emulator-"):
        p.error("Use a dedicated test emulator; tests create synthetic sessions")
    adb = [str(Path(args.sdk).resolve() / "platform-tools/adb"), "-s", args.device]
    out = Path(args.output).resolve(); out.mkdir(parents=True, exist_ok=True)

    def run(*cmd, timeout=30):
        return subprocess.check_output(adb + list(cmd), text=True, timeout=timeout).strip()

    def old_override(kind):
        return next((s.split(": ", 1)[1] for s in run("shell", "wm", kind).splitlines() if s.startswith("Override")), "reset")

    old = {"size": old_override("size"), "density": old_override("density"), "font": run("shell", "settings", "get", "system", "font_scale")}
    run("root"); run("wait-for-device")
    results = []
    try:
        for name, size, density, font in CASES:
            if args.case and name != args.case:
                continue
            print(f"Testing {name}: {size}, density {density}, font {font}", flush=True)
            run("shell", "am", "force-stop", "ai.frontier.mobile")
            run("shell", "wm", "size", size); run("shell", "wm", "density", density)
            run("shell", "settings", "put", "system", "font_scale", font)
            time.sleep(1)
            log = run("shell", "am", "instrument", "-w", "-e", "case", name, "ai.frontier.mobile.test/ai.frontier.mobile.AdaptiveSmoke", timeout=90)
            (out / f"{name}.log").write_text(log + "\n")
            print(log, flush=True)
            if (out / name).exists():
                shutil.rmtree(out / name)
            run("pull", f"/data/user/0/ai.frontier.mobile/files/ui-checks/{name}", str(out / name))
            results.append(dict(name=name, pixels=size, density=int(density), font_scale=float(font), passed=f"PASS: Adaptive UI {name}" in log))
    finally:
        run("shell", "am", "force-stop", "ai.frontier.mobile")
        run("shell", "wm", "size", old["size"]); run("shell", "wm", "density", old["density"])
        run("shell", "settings", "put", "system", "font_scale", old["font"])
        (out / "results.json").write_text(json.dumps(results, indent=2) + "\n")
    if not all(r["passed"] for r in results):
        raise SystemExit("Some adaptive checks failed; inspect logs and screenshots")


if __name__ == "__main__":
    main()
