#!/usr/bin/env bash
# ==============================================================
#  04_test_endpoints.sh — SecureVault Phase 5
#  Acquires a valid Entra ID token and tests all 3 endpoints.
#
#  Auth flow tested:
#    Client Credentials Grant (Service Principal → Entra ID → JWT)
#    JWT presented as 'Authorization: Bearer <token>'
#
#  Prerequisites: jq, curl  (brew install jq / apt install jq)
#  Usage:
#    source ../.env
#    ./scripts/04_test_endpoints.sh
# ==============================================================

set -euo pipefail

ENV_FILE="$(dirname "$0")/../.env"
if [ -f "$ENV_FILE" ]; then
  set -a; source "$ENV_FILE"; set +a
fi

: "${AZURE_TENANT_ID:?}"
: "${AZURE_CLIENT_ID:?}"
: "${AZURE_CLIENT_SECRET:?}"
: "${FUNCTION_APP_CLIENT_ID:?}"
: "${FUNCTION_APP_NAME:?}"

BASE_URL="https://${FUNCTION_APP_NAME}.azurewebsites.net/api"

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  SecureVault — Phase 5: Endpoint Tests          ║"
echo "╚══════════════════════════════════════════════════╝"
echo ""
echo "  API Base URL: $BASE_URL"
echo ""

# ==============================================================
#  Step 1: Acquire token via Client Credentials flow
# ==============================================================
echo "🔑  Acquiring Entra ID token (client credentials flow)..."

TOKEN_RESPONSE=$(curl -s -X POST \
  "https://login.microsoftonline.com/${AZURE_TENANT_ID}/oauth2/v2.0/token" \
  -H "Content-Type: application/x-www-form-urlencoded" \
  -d "grant_type=client_credentials" \
  -d "client_id=${AZURE_CLIENT_ID}" \
  -d "client_secret=${AZURE_CLIENT_SECRET}" \
  -d "scope=api://${FUNCTION_APP_CLIENT_ID}/.default")

ACCESS_TOKEN=$(echo "$TOKEN_RESPONSE" | python3 -c \
  "import sys,json; d=json.load(sys.stdin); print(d.get('access_token','ERROR: ' + d.get('error_description','unknown')))")

if [[ "$ACCESS_TOKEN" == ERROR* ]]; then
  echo "❌  Failed to acquire token: $ACCESS_TOKEN"
  exit 1
fi

echo "    ✅  Token acquired (JWT)"
echo "    Header: $(echo "$ACCESS_TOKEN" | cut -d. -f1 | base64 -d 2>/dev/null | python3 -m json.tool 2>/dev/null || echo '(base64 decode skipped)')"
echo ""

AUTH_HEADER="Authorization: Bearer $ACCESS_TOKEN"

# ==============================================================
#  Test 1: GET /api/documents — list blobs  (FR-07)
# ==============================================================
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  TEST 1 — GET /api/documents (list blobs)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

RESPONSE=$(curl -s -w "\nHTTP_STATUS:%{http_code}" \
  -H "$AUTH_HEADER" \
  "$BASE_URL/documents")

HTTP_STATUS=$(echo "$RESPONSE" | grep "HTTP_STATUS" | cut -d: -f2)
BODY=$(echo "$RESPONSE" | grep -v "HTTP_STATUS")

echo "  Status: $HTTP_STATUS"
echo "$BODY" | python3 -m json.tool 2>/dev/null || echo "$BODY"

if [ "$HTTP_STATUS" == "200" ]; then
  echo "  ✅  PASS — 200 OK with document listing"
else
  echo "  ❌  FAIL — Expected 200, got $HTTP_STATUS"
fi

echo ""

# ==============================================================
#  Test 2: GET /api/documents/sample.txt — SAS URL  (FR-08)
# ==============================================================
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  TEST 2 — GET /api/documents/sample.txt (SAS URL)"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

RESPONSE=$(curl -s -w "\nHTTP_STATUS:%{http_code}" \
  -H "$AUTH_HEADER" \
  "$BASE_URL/documents/sample.txt")

HTTP_STATUS=$(echo "$RESPONSE" | grep "HTTP_STATUS" | cut -d: -f2)
BODY=$(echo "$RESPONSE" | grep -v "HTTP_STATUS")

echo "  Status: $HTTP_STATUS"
echo "$BODY" | python3 -m json.tool 2>/dev/null || echo "$BODY"

if [ "$HTTP_STATUS" == "200" ]; then
  echo "  ✅  PASS — 200 OK with SAS URL"
  SAS_URL=$(echo "$BODY" | python3 -c "import sys,json; print(json.load(sys.stdin).get('sas_url',''))" 2>/dev/null || true)
  if [ -n "$SAS_URL" ]; then
    echo ""
    echo "  🔗  Verifying SAS URL (direct blob download)..."
    SAS_STATUS=$(curl -s -o /dev/null -w "%{http_code}" "$SAS_URL")
    if [ "$SAS_STATUS" == "200" ]; then
      echo "  ✅  SAS URL works — blob downloaded directly from Storage"
    else
      echo "  ⚠️   SAS URL returned $SAS_STATUS (may need propagation time)"
    fi
  fi
else
  echo "  ❌  FAIL — Expected 200, got $HTTP_STATUS"
fi

echo ""

# ==============================================================
#  Test 3: POST /api/documents — upload  (FR-09)
# ==============================================================
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  TEST 3 — POST /api/documents?filename=test-upload.txt"
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"

RESPONSE=$(curl -s -w "\nHTTP_STATUS:%{http_code}" \
  -X POST \
  -H "$AUTH_HEADER" \
  -H "Content-Type: text/plain" \
  --data "SecureVault upload test — $(date -u)" \
  "$BASE_URL/documents?filename=test-upload.txt")

HTTP_STATUS=$(echo "$RESPONSE" | grep "HTTP_STATUS" | cut -d: -f2)
BODY=$(echo "$RESPONSE" | grep -v "HTTP_STATUS")

echo "  Status: $HTTP_STATUS"
echo "$BODY" | python3 -m json.tool 2>/dev/null || echo "$BODY"

if [ "$HTTP_STATUS" == "201" ]; then
  echo "  ✅  PASS — 201 Created"
else
  echo "  ❌  FAIL — Expected 201, got $HTTP_STATUS"
fi

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  Phase 5 complete. Next: 05_negative_test.sh   ║"
echo "╚══════════════════════════════════════════════════╝"
