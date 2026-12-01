#!/usr/bin/env python3
"""Assemble a relocatable Windows x64 runtime; never copy a developer venv/home."""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
import subprocess
import tarfile
import urllib.request
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
WINDOWS = ROOT / "windowsapp"


def run(*args: str | Path) -> None:
    subprocess.run([str(a) for a in args], cwd=ROOT, check=True)


def digest(path: Path) -> str:
    with path.open("rb") as stream:
        return hashlib.file_digest(stream, "sha256").hexdigest()


def archive(name: str, spec: dict[str, str], cache: Path) -> Path:
    path = cache / (name + (".tar.gz" if spec["url"].endswith(".tar.gz") else ".zip"))
    if not path.exists() or digest(path) != spec["sha256"]:
        partial = path.with_suffix(".partial")
        urllib.request.urlretrieve(spec["url"], partial)
        if digest(partial) != spec["sha256"]:
            partial.unlink()
            raise RuntimeError(f"{name}: checksum mismatch")
        partial.replace(path)
    return path


def extract(path: Path, destination: Path) -> None:
    destination.mkdir(parents=True)
    if path.name.endswith(".tar.gz"):
        with tarfile.open(path) as source:
            source.extractall(destination, filter="data")
    else:
        with zipfile.ZipFile(path) as source:
            for name in source.namelist():
                if not (destination / name).resolve().is_relative_to(destination.resolve()):
                    raise RuntimeError("Unsafe archive entry")
            source.extractall(destination)


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--app-dir", type=Path, default=WINDOWS / "dist/app")
    args = parser.parse_args()
    app = args.app_dir.resolve()
    cache = WINDOWS / ".runtime-cache"
    cache.mkdir(exist_ok=True)
    versions = json.loads((WINDOWS / "runtime-versions.json").read_text())
    runtime = app / "Runtime"
    staging = app / "Runtime.staging"
    if staging.exists():
        shutil.rmtree(staging)
    staging.mkdir(parents=True)
    for name, spec in versions.items():
        extract(archive(name, spec, cache), staging / name)
    python = staging / "python"
    # Use normal site initialization so approved tool installs can live in the
    # per-workspace PYTHONPATH overlay. PYTHONHOME is set explicitly at launch.
    (python / "python312._pth").unlink()
    shutil.copy2(python / "python.exe", python / "python3.exe")
    # MinGit's sh.exe is GNU Bash. Supply its usual name without installing Git.
    shutil.copy2(staging / "git/usr/bin/sh.exe", staging / "git/usr/bin/bash.exe")
    requirements = cache / "requirements-windows.txt"
    run("uv", "export", "--quiet", "--frozen", "--no-dev", "--extra", "document-readers",
        "--no-emit-project", "--output-file", requirements)
    site = python / "Lib/site-packages"
    run("uv", "pip", "install", "--target", site, "--python-version", "3.12",
        "--python-platform", "x86_64-pc-windows-msvc", "--only-binary", ":all:",
        "--no-config", "--require-hashes", "-r", requirements)
    wheels = cache / "wheels"
    run("uv", "build", "--wheel", "--out-dir", wheels)
    wheel = next(wheels.glob("frontier_agent-*.whl"))
    run("uv", "pip", "install", "--no-deps", "--target", site,
        "--python-version", "3.12", "--python-platform", "x86_64-pc-windows-msvc", wheel)
    shutil.copy2(requirements, staging / "requirements-windows.txt")
    shutil.copy2(WINDOWS / "runtime-versions.json", staging / "versions.json")
    notices = staging / "Notices"
    notices.mkdir()
    for name in ("codex-LICENSE", "codex-NOTICE"):
        shutil.copy2(ROOT / "iosapp/Runtime/Notices" / name, notices / name)
    for name in ("GPL-2.0.txt", "GPL-3.0.txt"):
        shutil.copy2(ROOT / "iosapp/Runtime/Notices" / name, notices / name)
    shutil.copy2(WINDOWS / "Notices/RUNTIME.md", notices / "RUNTIME.md")
    # Keep Python wheel metadata/licenses and every upstream Codex resource.
    required = ["python/python.exe", "python/python3.exe", "git/usr/bin/bash.exe",
                "codex/bin/codex.exe", "codex/bin/codex-exec-server.exe",
                "codex/codex-resources/codex-command-runner.exe",
                "codex/codex-resources/codex-windows-sandbox-setup.exe",
                "codex/codex-path/rg.exe"]
    if any(not (staging / name).is_file() for name in required):
        raise RuntimeError("Runtime archive is incomplete")
    hashes = {str(p.relative_to(staging)).replace("\\", "/"): digest(p)
              for p in sorted(staging.rglob("*")) if p.is_file()}
    (staging / "manifest.json").write_text(json.dumps(hashes, indent=2) + "\n", encoding="utf-8")
    if runtime.exists():
        shutil.rmtree(runtime)
    staging.rename(runtime)
    print(f"Bundled {len(hashes)} runtime files in {runtime}")


if __name__ == "__main__":
    main()
