#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
/usr/bin/python3 -B scripts/test_cursor.py
SDK="${JUGGLE_SDK:-$(xcrun --show-sdk-path)}"
swift build --build-system native --sdk "$SDK"
BIN="$(swift build --build-system native --sdk "$SDK" --show-bin-path)"
swiftc -sdk "$SDK" -I "$BIN/Modules" -F "$BIN" -Xlinker -rpath -Xlinker "$BIN" \
  scripts/test-agents.swift "$BIN"/Juggle.build/*.swift.o -o "$BIN/test-agents"
JUGGLE_HOME="$BIN/test-home" JUGGLE_AGENTS_ONLY=1 "$BIN/test-agents" -watchAgentWindows NO
