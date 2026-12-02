#!/usr/bin/env python3
"""Build a directly installable APK using only the official Android SDK and JDK.

Alternative to Gradle for restricted networks. SDK licenses/tools must already
be installed. Signing key stays local; never copy it into source control.
"""
from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
import shutil
import subprocess
import zipfile
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--sdk", default=os.environ.get("ANDROID_HOME"))
    parser.add_argument("--jdk", default=os.environ.get("JAVA_HOME"))
    parser.add_argument("--keystore", default=str(Path.home() / ".android" / "fa-development.keystore"))
    parser.add_argument("--abi", choices=("arm64-v8a", "x86_64"), action="append", help="Build a device-specific APK")
    args = parser.parse_args()
    if not args.sdk or not args.jdk:
        parser.error("Set ANDROID_HOME / JAVA_HOME or pass --sdk and --jdk")
    root = Path(__file__).resolve().parent
    spec = importlib.util.spec_from_file_location("richtext_deps", root / "prepare-richtext.py")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    mathlib = module.prepare()
    pdfspec = importlib.util.spec_from_file_location("pdf_deps", root / "prepare-pdf.py")
    pdfmodule = importlib.util.module_from_spec(pdfspec)
    pdfspec.loader.exec_module(pdfmodule)
    pdflib = pdfmodule.prepare()
    pdfjars = sorted(pdflib.glob("*.jar"))
    abis = args.abi or ["arm64-v8a", "x86_64"]
    binary_hashes = json.loads((root / "codex-binaries.json").read_text())
    for abi in abis:
        binary = root / "app/src/main/jniLibs" / abi / "libcodex.so"
        if not binary.is_file():
            parser.error(f"Run prepare-codex.py for {abi} first")
        with binary.open("rb") as source:
            if hashlib.file_digest(source, "sha256").hexdigest() != binary_hashes[abi]:
                parser.error(f"Official CLI binary hash mismatch for {abi}; run prepare-codex.py again")
    sdk, jdk = Path(args.sdk).resolve(), Path(args.jdk).resolve()
    tools = sdk / "build-tools" / "35.0.0"
    android_jar = sdk / "platforms" / "android-35" / "android.jar"
    build = root / "app" / "build" / "standalone"
    for child in ("classes", "dex", "generated"):
        if (build / child).exists():
            shutil.rmtree(build / child)
        (build / child).mkdir(parents=True, exist_ok=True)
    env = dict(os.environ, JAVA_HOME=str(jdk))
    env["PATH"] = str(jdk / "bin") + os.pathsep + env.get("PATH", "")

    def run(*command: object) -> None:
        subprocess.run([str(part) for part in command], check=True, env=env)

    manifest = (root / "app/src/main/AndroidManifest.xml").read_text()
    (build / "AndroidManifest.xml").write_text(manifest.replace('<manifest xmlns:', '<manifest package="ai.frontier.mobile" xmlns:'))
    run(tools / "aapt2", "compile", "--dir", root / "app/src/main/res", "-o", build / "resources.zip")
    run(tools / "aapt2", "compile", "--dir", mathlib / "res", "-o", build / "math-resources.zip")
    run(tools / "aapt2", "link", "-o", build / "resources.apk", "-I", android_jar,
        "--manifest", build / "AndroidManifest.xml", "--java", build / "generated",
        "--extra-packages", "ru.noties.jlatexmath", "--auto-add-overlay", "--min-sdk-version", "26", "--target-sdk-version", "35", "--version-code", "11",
        "--version-name", "0.8.0", "-A", root / "app/src/main/assets", "-A", mathlib / "assets", "-A", pdflib / "assets", build / "resources.zip", "-R", build / "math-resources.zip")
    sources = sorted((root / "app/src/main/java").rglob("*.java")) + sorted((build / "generated").rglob("*.java"))
    run(jdk / "bin/javac", "-encoding", "UTF-8", "-source", "17", "-target", "17",
        "-classpath", os.pathsep.join(map(str, [android_jar, mathlib / "classes.jar", *pdfjars])), "-d", build / "classes", *sources)
    run(tools / "d8", "--lib", android_jar, "--min-api", "26", "--output", build / "dex",
        *sorted((build / "classes").rglob("*.class")), mathlib / "classes.jar", *pdfjars)
    shutil.copy2(build / "resources.apk", build / "unsigned.apk")
    with zipfile.ZipFile(build / "unsigned.apk", "a", compression=zipfile.ZIP_DEFLATED) as apk:
        for dex in (build / "dex").glob("*.dex"):
            apk.write(dex, dex.name)
        for abi in abis:
            apk.write(root / "app/src/main/jniLibs" / abi / "libcodex.so", f"lib/{abi}/libcodex.so")
    run(tools / "zipalign", "-f", "-p", "4", build / "unsigned.apk", build / "aligned.apk")
    keystore = Path(args.keystore).resolve()
    keystore.parent.mkdir(parents=True, exist_ok=True)
    if not keystore.exists():
        run(jdk / "bin/keytool", "-genkeypair", "-keystore", keystore, "-alias", "fa-development",
            "-storepass", "android", "-keypass", "android", "-keyalg", "RSA", "-keysize", "2048",
            "-validity", "10000", "-dname", "CN=FrontierAgent Local Development")
        keystore.chmod(0o600)
    suffix = "-" + abis[0] if len(abis) == 1 else ""
    output = root / "dist" / f"FrontierAgent-android-0.8.0{suffix}.apk"
    output.parent.mkdir(exist_ok=True)
    run(tools / "apksigner", "sign", "--ks", keystore, "--ks-key-alias", "fa-development",
        "--ks-pass", "pass:android", "--key-pass", "pass:android", "--out", output, build / "aligned.apk")
    run(tools / "apksigner", "verify", "--verbose", output)
    print(f"APK: {output}")


if __name__ == "__main__":
    main()
