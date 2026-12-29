#!/usr/bin/env bash
set -euo pipefail

BASE_URL="${UART_API_BASE_URL:-https://u-art.onrender.com}"
PYTHON_BIN=""
for candidate in python3.14 python3.13 python3.12 python3.11 python3; do
  if command -v "$candidate" >/dev/null 2>&1; then
    PYTHON_BIN="$candidate"
    break
  fi
done

if [ -z "$PYTHON_BIN" ]; then
  echo "ERROR: No Python interpreter found."
  exit 1
fi

FAILED=0
echo "=== [1/3] Render Health & Security Headers ($BASE_URL) ==="
HEALTH_HEADERS="$(mktemp)"
HEALTH_BODY="$(mktemp)"
trap 'rm -f "$HEALTH_HEADERS" "$HEALTH_BODY"' EXIT

HEALTH_CODE="$(curl -sS -D "$HEALTH_HEADERS" -o "$HEALTH_BODY" -w "%{http_code}" --max-time 20 "$BASE_URL/api/health")"
echo "HTTP $HEALTH_CODE Body: $(cat "$HEALTH_BODY")"
if [ "$HEALTH_CODE" != "200" ]; then
  echo "FAIL: /api/health returned HTTP $HEALTH_CODE (expect 200)"
  FAILED=1
fi
if grep -qi "^x-powered-by:" "$HEALTH_HEADERS"; then
  echo "FAIL: x-powered-by header is still exposed (old deploy?)"
  FAILED=1
else
  echo "PASS: x-powered-by header removed"
fi
if grep -q "uriPreview" "$HEALTH_BODY"; then
  echo "FAIL: uriPreview is still exposed (old deploy?)"
  FAILED=1
else
  echo "PASS: uriPreview removed"
fi
STALE_STATUS="$("$PYTHON_BIN" -c "
import json
d = json.load(open('$HEALTH_BODY'))
print(f\"{d.get('dataStale')}|{d.get('dataAgeHours')}|{d.get('latestUpdatedAt')}\")
")"
IFS='|' read -r DATA_STALE DATA_AGE_HOURS LATEST_UPDATED <<< "$STALE_STATUS"
if [ "$DATA_STALE" = "True" ]; then
  echo "WARN: Live data is stale (${DATA_AGE_HOURS}h > 18h, latest=$LATEST_UPDATED). Check GitHub Actions schedule!"
  FAILED=1
else
  echo "PASS: Data freshness OK (age=${DATA_AGE_HOURS}h, latest=$LATEST_UPDATED)"
fi

echo ""
echo "=== [2/3] Regex Injection Escape Check (?q=.*) ==="
REGEX_BODY="$(mktemp)"
REGEX_CODE="$(curl -sS -o "$REGEX_BODY" -w "%{http_code}" --max-time 20 "$BASE_URL/api/performances?q=.*")"
REGEX_COUNT="$("$PYTHON_BIN" -c "import sys,json; d=json.load(open('$REGEX_BODY')); print(len(d) if isinstance(d,list) else 'ERR')")"
rm -f "$REGEX_BODY"
echo "HTTP $REGEX_CODE Matches for literal '.*': $REGEX_COUNT (expect 0)"
if [ "$REGEX_CODE" != "200" ] || [ "$REGEX_COUNT" != "0" ]; then
  echo "FAIL: regex escape check failed"
  FAILED=1
fi

echo ""
echo "=== [3/3] Live Performance Metadata Stats ==="
PERF_BODY="$(mktemp)"
PERF_CODE="$(curl -sS -o "$PERF_BODY" -w "%{http_code}" --max-time 20 "$BASE_URL/api/performances")"
if [ "$PERF_CODE" != "200" ]; then
  echo "FAIL: /api/performances returned HTTP $PERF_CODE"
  rm -f "$PERF_BODY"
  exit 1
fi
"$PYTHON_BIN" -c "
import sys, json
data = json.load(open('$PERF_BODY'))
if not isinstance(data, list):
    print('API returned non-list:', data)
    sys.exit(1)
total = len(data)
missing_price = sum(1 for d in data if not (d.get('price') or '').strip())
empty_links = sum(1 for d in data if not d.get('bookingLinks'))
legacy_soldout = sum(1 for d in data if 'isSoldOut' in d)
http_posters = sum(1 for d in data if (d.get('posterUrl') or '').startswith('http://'))
updates = sorted(d.get('updatedAt', '') for d in data if d.get('updatedAt'))
print(f'total={total} missing_price={missing_price} empty_links={empty_links} legacy_isSoldOut={legacy_soldout} http_posters={http_posters}')
print(f'latest_updatedAt={updates[-1] if updates else \"none\"}')
"
rm -f "$PERF_BODY"

if [ "$FAILED" != "0" ]; then
  exit 1
fi

if [ "${1:-}" = "--sync" ]; then
  echo ""
  echo "=== [Optional] One-Time Local Crawler Sync (no secrets saved) ==="
  if [ -z "${MONGO_URI:-}" ]; then
    read -r -s -p "Enter MONGO_URI (hidden): " MONGO_URI
    echo ""
    export MONGO_URI
  fi
  if [ -z "${KOPIS_API_KEY:-}" ]; then
    read -r -s -p "Enter KOPIS_API_KEY (hidden): " KOPIS_API_KEY
    echo ""
    export KOPIS_API_KEY
  fi
  (
    cd "$(dirname "$0")/../backend/crawler"
    "$PYTHON_BIN" -c "import sys; from main import full_sync_job; _, fail, _ = full_sync_job(); sys.exit(1 if fail else 0)"
    "$PYTHON_BIN" deduplicate.py
    "$PYTHON_BIN" validate_data_quality.py
  )
fi
