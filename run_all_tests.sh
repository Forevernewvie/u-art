#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"

echo "========================================="
echo "🎭 U-Art Full-Stack E2E Test Suite"
echo "========================================="

PYTHON_BIN=""
for candidate in python3 python3.14 python3.13 python3.12 python3.11; do
  if command -v "$candidate" >/dev/null 2>&1 && "$candidate" -m pytest --version >/dev/null 2>&1; then
    PYTHON_BIN="$candidate"
    break
  fi
done

if [ -z "$PYTHON_BIN" ]; then
  echo "ERROR: No Python interpreter with pytest found."
  exit 1
fi

echo ""
echo "▶ [1/5] Checking Dart Formatting..."
dart format --output=none --set-exit-if-changed lib test integration_test
echo "✔ Formatting clean"

echo ""
echo "▶ [2/5] Running Flutter Static Analysis..."
flutter analyze
echo "✔ Zero lint issues found"

echo ""
echo "▶ [3/5] Running Flutter Unit, Widget & Robustness Tests..."
flutter test --coverage
echo "✔ All Flutter tests passed"

echo ""
echo "▶ [4/5] Running Python Crawler & Smart Merge Tests ($PYTHON_BIN)..."
"$PYTHON_BIN" -m pytest backend/tests/
echo "✔ All Python Crawler & Pipeline tests passed"

echo ""
echo "▶ [5/5] Running Node.js API Integration & Security Tests..."
npm --prefix backend/api test
echo "✔ All Node.js API tests passed"

echo ""
echo "========================================="
echo "🎉 FULL-STACK TEST SUITE PASSED (100%)"
echo "========================================="
