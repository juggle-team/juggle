#!/bin/bash
# Every check the code must pass, the same on a Mac and in CI (.github/workflows/ci.yml).
# Usage: bash scripts/check.sh [lint|types|unit|e2e|all]   (default: all)
set -euo pipefail
cd "$(dirname "$0")/.."

lint() {
  echo "== Lint"
  command -v swiftlint >/dev/null || { echo "SwiftLint isn't installed: brew install swiftlint" >&2; exit 1; }
  # (The files git tracks: what CI sees, whatever else is lying in the folder.)
  git ls-files -z 'Sources/*.swift' 'Tests/*.swift' | xargs -0 swiftlint lint --strict --quiet
  shellcheck install.sh scripts/*.sh
}

types() {
  echo "== Type check"
  # Swift: the compiler is the type checker; a warning counts as an error.
  swift build -c release -Xswiftc -warnings-as-errors
  # The Chrome extension's JavaScript, against Chrome's own types (tools kept out of the extension's folder).
  local tools="${TMPDIR:-/tmp}/juggle-typecheck"
  if [ ! -x "$tools/node_modules/.bin/tsc" ]; then
    mkdir -p "$tools"
    npm install --prefix "$tools" --no-audit --no-fund --silent typescript@5 @types/chrome@0 >/dev/null
  fi
  "$tools/node_modules/.bin/tsc" --noEmit --allowJs --checkJs --strict false --noImplicitAny false \
    --target es2022 --lib es2022,dom,dom.iterable --types chrome --typeRoots "$tools/node_modules/@types" \
    chrome-extension/*.js
  # The Python scripts.
  python3 -m py_compile scripts/*.py
}

unit() {
  echo "== Unit tests"
  swift test
}

e2e() {
  JUGGLE_SHOTS=1 swift test --filter ProjectListTests/testPicture
  echo "== End-to-end tests"
  swift build -c release
  python3 scripts/e2e.py .build/release/Juggle
}

case "${1:-all}" in
  lint) lint ;;
  types) types ;;
  unit) unit ;;
  e2e) e2e ;;
  all) lint; types; unit; e2e ;;
  *) echo "Usage: bash scripts/check.sh [lint|types|unit|e2e|all]" >&2; exit 2 ;;
esac
