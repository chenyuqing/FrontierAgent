#!/bin/bash
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
plutil -lint "$TASK_ROOT/Frontier.xcodeproj/project.pbxproj" "$TASK_ROOT/App/Info.plist" "$TASK_ROOT/App/PrivacyInfo.xcprivacy"
swift run --package-path "$TASK_ROOT" FrontierCoreChecks
swift run --package-path "$TASK_ROOT" FrontierCodexChecks
swift run --package-path "$TASK_ROOT" FrontierSettingsChecks
swift build --package-path "$TASK_ROOT" --product NativePreview
