#!/usr/bin/env python3
"""Fetch the pinned, unmodified native math renderer for standalone SDK builds."""
import hashlib
import urllib.request
import zipfile
from pathlib import Path

VERSION = "0.2.0"
SHA256 = "b16824328d45ed86892f7f8aa74a542fc361b8a94004de8ca5ae86113b78a89f"

def prepare():
    root = Path(__file__).resolve().parent
    dest = root / 'app/build/dependencies/jlatexmath'
    dest.mkdir(parents=True, exist_ok=True)
    archive = dest / 'library.aar'
    if not archive.exists():
        urllib.request.urlretrieve(f'https://repo.maven.apache.org/maven2/ru/noties/jlatexmath-android/{VERSION}/jlatexmath-android-{VERSION}.aar', archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != SHA256:
        raise RuntimeError('Math library checksum mismatch')
    with zipfile.ZipFile(archive) as z:
        z.extractall(dest)
    return dest

if __name__ == '__main__':
    print(prepare())
