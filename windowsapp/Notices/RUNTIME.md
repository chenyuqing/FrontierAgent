# Bundled Windows runtime

Versions and upstream archive SHA-256 values are in `Runtime/versions.json`.
Python dependencies are locked by `uv.lock`, with their resolved, hashed
requirements in `Runtime/requirements-windows.txt`. Each installed Python
distribution retains its `.dist-info` metadata and licenses.

- CPython 3.12.10: Python Software Foundation license, retained at
  `Runtime/python/LICENSE.txt`. Source: https://www.python.org/downloads/release/python-31210/
- Codex CLI 0.172.0: Apache-2.0; LICENSE and NOTICE are in this directory.
  The official Windows package is kept intact, including resource manifests,
  supporting executables and third-party notices under `Runtime/codex`.
  Source: https://github.com/openai/codex/tree/rust-v0.172.0
- MinGit 2.52.0.windows.1: Git and GNU Bash plus their runtime dependencies.
  Original notices and license texts remain under `Runtime/git/LICENSE.txt`,
  `Runtime/git/usr/share/licenses` and `Runtime/git/mingw64/share/licenses`.
  The bundled `bash.exe` is an unchanged copy of MinGit's GNU Bash `sh.exe`.
  Corresponding source and build recipes:
  https://github.com/git-for-windows/git/releases/tag/v2.52.0.windows.1
  https://github.com/git-for-windows/build-extra
  https://github.com/git-for-windows/MSYS2-packages
  https://github.com/git-for-windows/MINGW-packages

FA invokes these programs as separate processes. No user credentials or login
state are included. The runtime is installed privately for FA; it does not
change the system PATH or replace system Python/Git/Codex installations.
