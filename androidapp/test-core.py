#!/usr/bin/env python3
"""Run the portable core checks with JDK 17 and an org.json test dependency."""
from __future__ import annotations

import argparse
import subprocess
from pathlib import Path


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--jdk", required=True)
    parser.add_argument("--json-jar", required=True)
    args = parser.parse_args()
    root = Path(__file__).resolve().parent
    build = root / "app/build/core-tests"
    build.mkdir(parents=True, exist_ok=True)
    main_java = root / "app/src/main/java/ai/frontier/mobile"
    sources = [main_java / f"{name}.java" for name in ("Endpoint", "Workspace", "CancellableModel", "ModelClient", "StreamReply", "AgentEngine", "CodexReply", "CodexNetwork", "ResearchState", "ProviderHttp", "ModelGroup", "SessionRecovery", "ResearchExample", "SessionDeletion", "NetworkRecovery", "WebPages", "FathomSearch")]
    sources.extend(sorted((root / "app/src/test/java").rglob("*.java")))
    subprocess.run([str(Path(args.jdk) / "bin/javac"), "-encoding", "UTF-8", "-cp", args.json_jar,
                    "-d", str(build), *map(str, sources)], check=True)
    subprocess.run([str(Path(args.jdk) / "bin/java"), "-cp", f"{build}:{args.json_jar}",
                    "ai.frontier.mobile.CoreSmoke"], check=True)


if __name__ == "__main__":
    main()
