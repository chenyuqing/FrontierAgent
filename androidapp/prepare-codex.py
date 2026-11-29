#!/usr/bin/env python3
"""Fetch pinned official Codex builds, verify integrity, and stage APK libraries.

Range chunks are resumable. No upstream setup scripts are executed.
"""
from __future__ import annotations

import argparse
import base64
import concurrent.futures
import hashlib
import json
import shutil
import tarfile
import time
import urllib.request
from pathlib import Path

VERSION = "0.172.0"
BUILDS = {
    "arm64-v8a": ("arm64", "aarch64", "qLH5VdeTkPlknWgKkU11IlGMyyxKXp9vcj65libT3Zp4P3Kt7gEbK4YDXlDBqWtA09+fGnIUpWERs6BaNo86DA=="),
    "x86_64": ("x64", "x86_64", "YJq6Wz3PFXV5LZ0OQc3/o+gpM3pLmQ/8n8uM2zF/m0O/8zED+uSPT8Ln1KGRrqR8Q6eon9YdWlhueAunVTZ+eg=="),
}
CHUNK = 4 * 1024 * 1024


def download(url: str, target: Path, integrity: str) -> None:
    def valid() -> bool:
        return target.is_file() and base64.b64encode(hashlib.file_digest(target.open("rb"), "sha512").digest()).decode() == integrity
    if valid():
        return
    with urllib.request.urlopen(urllib.request.Request(url, headers={"Range": "bytes=0-0"}), timeout=60) as response:
        if response.status != 206:
            raise RuntimeError("Package host did not support validated range downloads")
        total = int(response.headers["Content-Range"].split("/")[1])
    parts = target.with_suffix(".parts")
    parts.mkdir(parents=True, exist_ok=True)
    count = (total + CHUNK - 1) // CHUNK

    def chunk(index: int) -> None:
        start, end = index * CHUNK, min((index + 1) * CHUNK, total) - 1
        path = parts / str(index)
        if path.exists() and path.stat().st_size == end - start + 1:
            return
        for attempt in range(6):
            try:
                req = urllib.request.Request(url, headers={"Range": f"bytes={start}-{end}"})
                with urllib.request.urlopen(req, timeout=90) as response:
                    if response.status != 206 or response.headers.get("Content-Range") != f"bytes {start}-{end}/{total}":
                        raise RuntimeError("Invalid package range")
                    with path.with_suffix(".tmp").open("wb") as out:
                        shutil.copyfileobj(response, out)
                if path.with_suffix(".tmp").stat().st_size != end - start + 1:
                    raise RuntimeError("Incomplete package range")
                path.with_suffix(".tmp").replace(path)
                print(f"{target.name}: chunk {index + 1}/{count}", flush=True)
                return
            except Exception:
                if attempt == 5:
                    raise
                time.sleep(min(2 ** attempt, 16))

    with concurrent.futures.ThreadPoolExecutor(max_workers=8) as pool:
        list(pool.map(chunk, range(count)))
    with target.open("wb") as out:
        for index in range(count):
            with (parts / str(index)).open("rb") as part:
                shutil.copyfileobj(part, out)
    if not valid():
        raise RuntimeError("Official package integrity mismatch; nothing was installed")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--abi", choices=list(BUILDS), action="append")
    parser.add_argument("--cache", type=Path, default=Path(".apodex/android-build/codex"))
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    args.cache.mkdir(parents=True, exist_ok=True)
    record_file = args.cache / "prepared.json"
    records = json.loads(record_file.read_text()) if record_file.exists() else []
    for abi in args.abi or BUILDS:
        npm_arch, rust_arch, integrity = BUILDS[abi]
        url = f"https://registry.npmjs.org/@openai/codex/-/codex-{VERSION}-linux-{npm_arch}.tgz"
        archive = args.cache / f"codex-{VERSION}-linux-{npm_arch}.tgz"
        download(url, archive, integrity)
        target = root / "app/src/main/jniLibs" / abi / "libcodex.so"
        target.parent.mkdir(parents=True, exist_ok=True)
        with tarfile.open(archive) as package:
            member = package.getmember(f"package/vendor/{rust_arch}-unknown-linux-musl/bin/codex")
            if not member.isfile():
                raise RuntimeError("Expected a regular executable")
            with package.extractfile(member) as source, target.open("wb") as out:
                shutil.copyfileobj(source, out)
        target.chmod(0o755)
        records = [record for record in records if record["abi"] != abi]
        records.append({"abi": abi, "version": VERSION, "source": url, "integrity": "sha512-" + integrity,
                        "binary_sha256": hashlib.file_digest(target.open("rb"), "sha256").hexdigest()})
        print(f"Verified official CLI staged for {abi}", flush=True)
    record_file.write_text(json.dumps(records, indent=2))


if __name__ == "__main__":
    main()
