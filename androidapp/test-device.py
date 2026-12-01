#!/usr/bin/env python3
"""Build a separate instrumentation APK and run it on the specified emulator.

Use only a fresh test emulator: this suite writes synthetic connection settings.
"""
from __future__ import annotations

import argparse
import os
import subprocess
import zipfile
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser()
    for name in ("sdk", "jdk", "keystore", "device"):
        parser.add_argument(f"--{name}", required=True)
    parser.add_argument("--build-only", action="store_true", help="Install instrumentation without running network checks")
    args = parser.parse_args()
    if not args.device.startswith("emulator-"):
        parser.error("Use a dedicated test emulator; this suite modifies test settings")
    root = Path(__file__).resolve().parent
    sdk, jdk = Path(args.sdk).resolve(), Path(args.jdk).resolve()
    build = root / "app/build/device-tests"
    for name in ("classes", "dex"):
        (build / name).mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, JAVA_HOME=str(jdk))
    env["PATH"] = str(jdk / "bin") + os.pathsep + env.get("PATH", "")
    tools, android_jar = sdk / "build-tools/35.0.0", sdk / "platforms/android-35/android.jar"

    def run(*command: object) -> None:
        subprocess.run(list(map(str, command)), check=True, env=env)

    (build / "AndroidManifest.xml").write_text('''<manifest xmlns:android="http://schemas.android.com/apk/res/android" package="ai.frontier.mobile.test">
      <uses-sdk android:minSdkVersion="26" android:targetSdkVersion="35" />
      <application android:label="FA device tests" />
      <instrumentation android:name="ai.frontier.mobile.ImprovementsSmoke" android:targetPackage="ai.frontier.mobile" />
      <instrumentation android:name="ai.frontier.mobile.DeletionSmoke" android:targetPackage="ai.frontier.mobile" />
      <instrumentation android:name="ai.frontier.mobile.NavigationSmoke" android:targetPackage="ai.frontier.mobile" />
      <instrumentation android:name="ai.frontier.mobile.RichTextSmoke" android:targetPackage="ai.frontier.mobile" />
      <instrumentation android:name="ai.frontier.mobile.ParitySmoke" android:targetPackage="ai.frontier.mobile" />
      <instrumentation android:name="ai.frontier.mobile.DeviceSmoke" android:targetPackage="ai.frontier.mobile" />
      <instrumentation android:name="ai.frontier.mobile.CodexSmoke" android:targetPackage="ai.frontier.mobile" />
      <instrumentation android:name="ai.frontier.mobile.ResearchSmoke" android:targetPackage="ai.frontier.mobile" />
      <instrumentation android:name="ai.frontier.mobile.DocumentSmoke" android:targetPackage="ai.frontier.mobile" />
      <instrumentation android:name="ai.frontier.mobile.AdaptiveSmoke" android:targetPackage="ai.frontier.mobile" />
    </manifest>''')
    run(tools / "aapt2", "link", "-I", android_jar, "--manifest", build / "AndroidManifest.xml", "-o", build / "unsigned.apk")
    run(jdk / "bin/javac", "-encoding", "UTF-8", "-source", "17", "-target", "17", "-cp",
        f"{android_jar}:{root / 'app/build/standalone/classes'}", "-d", build / "classes",
        root / "app/src/test/java/ai/frontier/mobile/ReplyChecks.java",
        root / "app/src/test/java/ai/frontier/mobile/ResearchChecks.java",
        root / "app/src/test/java/ai/frontier/mobile/DocumentChecks.java",
        *sorted((root / "app/src/androidTest/java").rglob("*.java")))
    run(tools / "d8", "--lib", android_jar, "--min-api", "26", "--output", build / "dex",
        *sorted((build / "classes").rglob("*.class")))
    with zipfile.ZipFile(build / "unsigned.apk", "a", compression=zipfile.ZIP_DEFLATED) as archive:
        archive.write(build / "dex/classes.dex", "classes.dex")
    run(tools / "zipalign", "-f", "4", build / "unsigned.apk", build / "aligned.apk")
    run(tools / "apksigner", "sign", "--ks", Path(args.keystore).resolve(), "--ks-pass", "pass:android",
        "--out", build / "test.apk", build / "aligned.apk")
    adb = sdk / "platform-tools/adb"
    run(adb, "-s", args.device, "install", "-r", build / "test.apk")
    if args.build_only:
        return
    result = subprocess.run([str(adb), "-s", args.device, "shell", "am", "instrument", "-w",
                             "ai.frontier.mobile.test/ai.frontier.mobile.DeviceSmoke"],
                            check=True, env=env, capture_output=True, text=True, timeout=180)
    print(result.stdout)
    if "PASS: Android activity" not in result.stdout:
        raise RuntimeError("Android instrumentation failed; see output above")


if __name__ == "__main__":
    main()
