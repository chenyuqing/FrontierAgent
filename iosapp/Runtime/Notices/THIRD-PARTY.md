# Runtime components

The native FA UI and research engine are Swift/SwiftUI. Embedded CLI components:

- **OpenMinis/ish-arm64**, commit `c5c264da19148512167aa493d7bd4e50aae1b74e`.
  Source: https://github.com/OpenMinis/ish-arm64
  GPLv3 with the additional upstream `LICENSE.IOS` statement; see bundled texts.
  Build change: only the VDSO cross compiler is selected via pinned Zig. `jit=false`.
  FA's C embedding glue is in `Runtime/Bridge/FAIsh.c`; it replaces the terminal app.
- **OpenAI Codex CLI 0.130.0**, unmodified official aarch64 Linux musl executable.
  Source: https://github.com/openai/codex/tree/rust-v0.130.0
  Apache-2.0; included LICENSE and NOTICE. Official npm platform archive and executable SHA-256 are in `versions.json`.
  Package: https://www.npmjs.com/package/@openai/codex/v/0.130.0-linux-arm64
  Only the executable is extracted; Node and npm are not bundled.
- **Alpine 3.21.3**: only BusyBox and musl are taken from the official aarch64 minirootfs.
  BusyBox: GPL-2.0-only; https://busybox.net/ and https://gitlab.alpinelinux.org/alpine/aports/-/tree/3.21-stable/main/busybox
  musl: MIT; https://musl.libc.org/ and https://gitlab.alpinelinux.org/alpine/aports/-/tree/3.21-stable/main/musl
  Alpine source archives: https://distfiles.alpinelinux.org/distfiles/v3.21/
  `prepare_codex.py` creates a minimal fakefs image, retaining guest link/mode metadata.

Reference design (not copied/executed as an installer):
https://github.com/OpenMinis/MinisSkills/tree/main/codex-on-ish

The Python TLS proxy, synthetic CA certificates, model catalog patch, OAuth token
poller and version spoof from the reference skill are not included. FA's native
relay forwards authentic CLI requests to the configured HTTPS provider with normal
system certificate validation. No user credentials are bundled.

For redistribution, include the corresponding FA/bridge source, exact upstream
source revisions, build scripts and all license texts required by the component
licenses. Merely linking this notice is not a substitute for providing source.
No App Store approval or distribution has been performed.
