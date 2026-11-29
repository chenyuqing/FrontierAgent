# FA · Native formatting update and Windows preview

- Android 0.6.1 (8)
- iOS 0.2.4 (6), source/build available; no public IPA or TestFlight
- macOS 0.1.1, Apple Silicon, macOS 14+
- Windows 0.1.0 preview, x64, Windows 10/11, WSL2 required

## Chat rendering

Common LaTeX math renders locally in native controls: `$…$`, `\(…\)`, `$$…$$`,
`\[…\]`, fractions, superscripts/subscripts, roots, sums and matrices supported
by the native renderer. Invalid/unsupported or incomplete formulas remain visible
as source. Full TeX document packages and arbitrary custom macros are not supported.

Tables use consistent columns, alignment, padded missing cells and horizontal
scrolling. Escaped `\|`, code-span pipes and math pipes no longer split a cell.
Code blocks retain original whitespace, and copying/exporting messages preserves
the complete Markdown and LaTeX source. No CDN, WebView or HTML execution.

## Windows preview

Native WPF interface with real FA ReAct / Agent Team workflows in local WSL2.
Model groups, manual discovery, selected models, reasoning effort, model-switch
retry, tool progress, approvals, local history, Markdown export and output folder.
Windows ego-browser requests are relayed over an existing local JSONL pipe.
Keys are protected using Windows DPAPI and excluded from browser environments.

Install WSL2/Ubuntu and FA Python dependencies separately. Codex CLI runs inside
WSL and must be installed/logged in there. Windows ego lite is a separate install.
The Windows app is unsigned and still needs physical-device / full real-provider
and browser validation. It does not yet include the mobile image-group editor.

## Package limits

Mac still requires the separately configured local FA Python runtime. DMG is
ad-hoc signed, not Apple notarized. Windows setup/portable binaries are unsigned.
Android uses the existing development signing identity. iOS signing remains
personal; no personal provisioning material is published.

## Validation

- Shared Apple parser: 20 cases, including currency, incomplete input, code delimiters and table pipes.
- iOS: simulator build succeeded; actual chat screenshots in light/dark mode checked. Corrected the iOS graphics coordinate flip so formulas render upright. Core 146, Codex/relay 82 and settings 27 checks passed. This version has not been installed on a physical iPhone.
- macOS: 100 core checks and native math/table screenshot checked. DMG integrity, app signature, ARM64 architecture, packaged math fonts and app launch passed; SOURCE.txt records a clean build.
- Android: 17 native renderer checks at 360/720dp, 157 portable core checks, and existing 35-case copy/retry/background suite. Both APKs retain API 26 and the same signing certificate as 0.6.0.
- Windows: 26 core checks, 36 Python bridge checks, native formula/DPAPI and 420/760/1100px rendering, silent install, installed-app rendering and uninstall all passed in [CI 46249635135](https://github.com/chenyuqing/FrontierAgent/actions/runs/46249635135). Complete WSL2 + real provider + Windows ego lite validation remains pending.

Final artifact verification is recorded in the release assets and SHA256SUMS.txt.
UI fixtures use synthetic content and make no paid model requests. The Android
math library's unmodified upstream source archive is included as a release asset.

Build commit: `c3701be48547fb529f11f6c821dd980aea82c010`. All platform tags point to
this immutable source revision. [Mobile CI 46249635140](https://github.com/chenyuqing/FrontierAgent/actions/runs/46249635140)
also passed. No changes to `run.sh` or the previously published release tags.

## Rendering examples

Synthetic content, captured from native renderers. Wide tables intentionally scroll
inside the message rather than stretching the conversation beyond the screen.

iPhone chat (light mode):

<img src="../mobile/screenshots/ios-richtext-0.2.4.png" width="300" alt="iPhone chat with correctly oriented fractions and a horizontally scrolling table">

Android at 360dp and Windows at 420px:

<img src="../mobile/screenshots/android-richtext-0.6.1.png" width="300" alt="Android native formula and table fixture">
<img src="../mobile/screenshots/windows-richtext-0.1.0.png" width="300" alt="Windows native formula and table fixture">
