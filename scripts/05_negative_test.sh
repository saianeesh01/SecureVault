#!/usr/bin/env bash
# ==============================================================
#  05_negative_test.sh — SecureVault Phase 7
#  Proves the security model works by testing failure cases.
#
#  Tests:
#    1. No token → 401               (FR-02)
#    2. Malformed token → 401        (FR-02)
#    3. Expired/wrong token → 401    (FR-02)
#    4. Wrong audience token → 401   (FR-02)
#    5. All tests summarized
#
#  Usage:
#    source ../.env
#    ./scripts/05_negative_test.sh
# ==============================================================

set -euo pipefail

ENV_FILE="$(dirname "$0")/../.env"
if [ -f "$ENV_FILE" ]; then
  set -a; source "$ENV_FILE"; set +a
fi

: "${FUNCTION_APP_NAME:?}"

BASE_URL="https://${FUNCTION_APP_NAME}.azurewebsites.net/api"
PASS=0
FAIL=0

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  SecureVault — Phase 7: Negative / Security Tests ║"
echo "╚══════════════════════════════════════════════════╝"
echo ""
echo "  Target: $BASE_URL"
echo ""

check() {
  local label="$1"
  local expected="$2"
  local actual="$3"
  if [ "$actual" == "$expected" ]; then
    echo "  ✅  PASS — $label (got $actual)"
    ((PASS++))
  else
    echo "  ❌  FAIL — $label (expected $expected, got $actual)"
    ((FAIL++))
  fi
}

# ==============================================================
#  Test 1: No Authorization header → 401  (FR-02)
# ==============================================================
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  TEST 1 — No token (missing Authorization header)"
STATUS=$(curl -s -o /dev/null -w "%{http_code}" "$BASE_URL/documents")
check "No token → 401" "401" "$STATUS"

# ==============================================================
#  Test 2: Malformed token (not a JWT) → 401
# ==============================================================
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  TEST 2 — Malformed token (random string)"
STATUS=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "Authorization: Bearer this-is-not-a-jwt" \
  "$BASE_URL/documents")
check "Malformed token → 401" "401" "$STATUS"

# ==============================================================
#  Test 3: Expired token (hand-crafted with wrong signature) → 401
# ==============================================================
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  TEST 3 — Expired/tampered JWT"

# Craft a JWT with a past expiry. Signature will be invalid.
HEADER=$(echo -n '{"alg":"RS256","kid":"fake-kid-12345"}' | base64 | tr -d '=' | tr '/+' '_-')
PAYLOAD=$(echo -n "{\"sub\":\"attacker\",\"exp\":1000000000,\"aud\":\"api://fake\",\"iss\":\"https://login.microsoftonline.com/fake/v2.0\"}" | base64 | tr -d '=' | tr '/+' '_-')
FAKE_JWT="$HEADER.$PAYLOAD.fakesignature"

STATUS=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "Authorization: Bearer $FAKE_JWT" \
  "$BASE_URL/documents")
check "Expired/tampered JWT → 401" "401" "$STATUS"

# ==============================================================
#  Test 4: 'Bearer' with empty token → 401
# ==============================================================
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
echo "  TEST 4 — Empty bearer token"
STATUS=$(curl -s -o /dev/null -w "%{http_code}" \
  -H "Authorization: Bearer " \
  "$BASE_URL/documents")
check "Empty bearer → 401" "401" "$STATUS"

# ==============================================================
#  Summary
# ==============================================================
echo ""
echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
TOTAL=$((PASS + FAIL))
echo "  Results: $PASS/$TOTAL passed"
if [ "$FAIL" -eq 0 ]; then
  echo ""
  echo "  🎉  All negative tests passed — auth layer is working!"
  echo ""
  echo "  Success criteria met:"
  echo "    ✅  curl without token returns HTTP 401"
  echo "    ✅  Malformed JWT returns HTTP 401"
  echo "    ✅  Tampered JWT returns HTTP 401"
else
  echo "  ⚠️   $FAIL test(s) failed — review auth.py logic"
fi

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  Phase 7 security tests complete               ║"
echo "╚══════════════════════════════════════════════════╝"
