#!/usr/bin/env python3
"""Pinned PDFBox Android and its declared crypto dependencies for SDK-only builds."""
import hashlib
import json
import urllib.request
import zipfile
from pathlib import Path

def prepare():
    root = Path(__file__).resolve().parent
    dest = root / 'app/build/dependencies/pdfbox'
    dest.mkdir(parents=True, exist_ok=True)
    for item in json.loads((root / 'pdf-dependencies.json').read_text()):
        file = dest / item['name']
        if not file.exists():
            urllib.request.urlretrieve(item['url'], file)
        if hashlib.sha256(file.read_bytes()).hexdigest() != item['sha256']:
            raise RuntimeError('PDF dependency checksum mismatch: ' + item['name'])
    with zipfile.ZipFile(dest / 'library.aar') as archive:
        archive.extractall(dest)
    return dest

if __name__ == '__main__':
    print(prepare())
