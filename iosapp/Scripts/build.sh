#!/bin/bash
set -euo pipefail
TASK_ROOT="$(cd "$(dirname "$0")/.." && pwd)"
TASK_MODE="${1:-simulator}"
if [ -z "${DEVELOPER_DIR:-}" ] && [ -d /Applications/Xcode.app/Contents/Developer ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
fi
if ! xcrun --find xcodebuild >/dev/null 2>&1 || ! xcodebuild -version >/dev/null 2>&1; then
  echo "需要完整 Xcode 和 iOS 开发组件。当前只有命令行工具时，可先运行 Scripts/check.sh 验证研究核心。" >&2
  exit 2
fi
if ! xcodebuild -checkFirstLaunchStatus >/dev/null 2>&1; then
  echo "Xcode 首次启动尚未完成。请打开 Xcode，确认许可并安装要求的组件，然后重新运行。" >&2
  exit 2
fi
case "$TASK_MODE" in
  simulator|test) TASK_PLATFORM=iphonesimulator ;;
  device-unsigned|archive|install) TASK_PLATFORM=iphoneos ;;
  *) echo "用法：$0 simulator | device-unsigned | archive | install | test" >&2; exit 2 ;;
esac
python3 "$TASK_ROOT/Scripts/verify_runtime.py" --platform "$TASK_PLATFORM"
mkdir -p "$TASK_ROOT/dist"
case "$TASK_MODE" in
  simulator)
    xcodebuild -project "$TASK_ROOT/Frontier.xcodeproj" -scheme Frontier -configuration Debug \
      -destination 'generic/platform=iOS Simulator' -derivedDataPath "$TASK_ROOT/DerivedData" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
    ditto "$TASK_ROOT/DerivedData/Build/Products/Debug-iphonesimulator/Frontier.app" "$TASK_ROOT/dist/Frontier-simulator.app"
    ;;
  device-unsigned)
    xcodebuild -project "$TASK_ROOT/Frontier.xcodeproj" -scheme Frontier -configuration Release \
      -destination 'generic/platform=iOS' -derivedDataPath "$TASK_ROOT/DerivedData" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO build
    ditto "$TASK_ROOT/DerivedData/Build/Products/Release-iphoneos/Frontier.app" "$TASK_ROOT/dist/Frontier-unsigned.app"
    echo "已生成未签名设备应用；它不能直接安装，请使用 Xcode 配置签名。"
    ;;
  archive)
    : "${FA_DEVELOPMENT_TEAM:?请设置自己的 Apple 开发团队 ID：FA_DEVELOPMENT_TEAM}"
    xcodebuild -project "$TASK_ROOT/Frontier.xcodeproj" -scheme Frontier -configuration Release \
      -destination 'generic/platform=iOS' -archivePath "$TASK_ROOT/dist/Frontier.xcarchive" \
      ARCHS=arm64 DEVELOPMENT_TEAM="$FA_DEVELOPMENT_TEAM" archive
    echo "归档完成。使用 Xcode Organizer 选择签名与分发方式；本脚本不会自动发布。"
    ;;
  install)
    : "${FA_DEVELOPMENT_TEAM:?请先在 Xcode 登录 Apple 账户，并设置 FA_DEVELOPMENT_TEAM}"
    : "${FA_DEVICE_ID:?请设置已连接且开启开发者模式的 iPhone ID：FA_DEVICE_ID}"
    xcodebuild -project "$TASK_ROOT/Frontier.xcodeproj" -scheme Frontier -configuration Release \
      -destination "id=$FA_DEVICE_ID" -derivedDataPath "$TASK_ROOT/DeviceDerivedData" \
      -allowProvisioningUpdates -allowProvisioningDeviceRegistration \
      ARCHS=arm64 DEVELOPMENT_TEAM="$FA_DEVELOPMENT_TEAM" build
    TASK_APP="$TASK_ROOT/DeviceDerivedData/Build/Products/Release-iphoneos/Frontier.app"
    codesign --verify --deep --strict "$TASK_APP"
    ditto "$TASK_APP" "$TASK_ROOT/dist/Frontier-device.app"
    xcrun devicectl device install app --device "$FA_DEVICE_ID" "$TASK_APP"
    xcrun devicectl device process launch --device "$FA_DEVICE_ID" ai.frontier.native
    ;;
  test)
    : "${FA_TEST_DESTINATION:?请设置已安装模拟器：FA_TEST_DESTINATION='platform=iOS Simulator,id=你的模拟器UUID'}"
    xcodebuild -project "$TASK_ROOT/Frontier.xcodeproj" -scheme Frontier -configuration Debug \
      -destination "$FA_TEST_DESTINATION" -derivedDataPath "$TASK_ROOT/DerivedData" \
      -parallel-testing-enabled NO -maximum-concurrent-test-simulator-destinations 1 \
      -resultBundlePath "$TASK_ROOT/dist/UI-$(date +%Y%m%d-%H%M%S).xcresult" ARCHS=arm64 CODE_SIGNING_ALLOWED=NO test
    ;;
  *) echo "用法：$0 simulator | device-unsigned | archive | install | test" >&2; exit 2 ;;
esac
