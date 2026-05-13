"""
auth.py — JWT validation for SecureVault
=========================================
Validates Entra ID bearer tokens on every inbound request.

How it works:
  1. Extracts the Authorization: Bearer <token> header
  2. Decodes the JWT header to find the key ID (kid)
  3. Fetches the JWKS from Entra ID's public endpoint (cached in memory)
  4. Verifies signature, issuer, audience, and expiry
  5. Returns the decoded claims on success, or raises AuthError on failure

No secrets are needed here — Entra ID's public JWKS endpoint is unauthenticated.
"""

import os
import logging
import time
from functools import lru_cache
from typing import Optional

import jwt
import requests
from jwt.algorithms import RSAAlgorithm

logger = logging.getLogger(__name__)


class AuthError(Exception):
    """Raised when a token is missing, malformed, or invalid."""
    def __init__(self, message: str, status_code: int = 401):
        self.message = message
        self.status_code = status_code
        super().__init__(message)


# ---------------------------------------------------------------------------
# JWKS fetching — cached so we don't hit Entra ID on every request
# ---------------------------------------------------------------------------

_jwks_cache: dict = {}
_jwks_fetched_at: float = 0.0
_JWKS_TTL_SECONDS = 3600  # Refresh JWKS every hour


def _get_jwks(tenant_id: str) -> dict:
    """
    Fetch the JSON Web Key Set from Entra ID's v2.0 discovery endpoint.
    Results are cached for 1 hour to minimize outbound calls.
    """
    global _jwks_cache, _jwks_fetched_at

    if _jwks_cache and (time.time() - _jwks_fetched_at) < _JWKS_TTL_SECONDS:
        return _jwks_cache

    jwks_url = (
        f"https://login.microsoftonline.com/{tenant_id}"
        f"/discovery/v2.0/keys"
    )
    logger.info("Refreshing JWKS from Entra ID: %s", jwks_url)

    resp = requests.get(jwks_url, timeout=10)
    resp.raise_for_status()

    _jwks_cache = resp.json()
    _jwks_fetched_at = time.time()
    return _jwks_cache


def _get_public_key(tenant_id: str, kid: str):
    """
    Resolve a specific public key by its key ID (kid) from the JWKS.
    The kid is embedded in the JWT header by Entra ID.
    """
    jwks = _get_jwks(tenant_id)
    for key_data in jwks.get("keys", []):
        if key_data.get("kid") == kid:
            return RSAAlgorithm.from_jwk(key_data)

    # If not found, force a JWKS refresh (key rotation) and try once more
    global _jwks_fetched_at
    _jwks_fetched_at = 0.0
    jwks = _get_jwks(tenant_id)
    for key_data in jwks.get("keys", []):
        if key_data.get("kid") == kid:
            return RSAAlgorithm.from_jwk(key_data)

    raise AuthError(f"Public key with kid '{kid}' not found in JWKS", 401)


# ---------------------------------------------------------------------------
# Main validation function
# ---------------------------------------------------------------------------

def validate_token(authorization_header: Optional[str]) -> dict:
    """
    Validate an Entra ID JWT bearer token.

    Args:
        authorization_header: The raw value of the 'Authorization' HTTP header.
                              Expected format: 'Bearer <token>'

    Returns:
        dict: Decoded JWT claims (sub, oid, name, roles, etc.)

    Raises:
        AuthError: If the token is missing, malformed, expired, or invalid.
    """
    # --- Step 1: Extract the token -----------------------------------------
    if not authorization_header:
        raise AuthError("Authorization header is required", 401)

    parts = authorization_header.split()
    if len(parts) != 2 or parts[0].lower() != "bearer":
        raise AuthError(
            "Authorization header must be 'Bearer <token>'", 401
        )

    token = parts[1]

    # --- Step 2: Get the key ID from the JWT header ------------------------
    try:
        unverified_header = jwt.get_unverified_header(token)
    except jwt.exceptions.DecodeError as exc:
        raise AuthError(f"Token is malformed: {exc}", 401) from exc

    kid = unverified_header.get("kid")
    if not kid:
        raise AuthError("Token header missing 'kid' claim", 401)

    # --- Step 3: Resolve config from environment ---------------------------
    tenant_id = os.environ.get("AZURE_TENANT_ID")
    audience = f"api://{os.environ.get('FUNCTION_APP_CLIENT_ID')}"

    if not tenant_id or not os.environ.get("FUNCTION_APP_CLIENT_ID"):
        logger.error(
            "AZURE_TENANT_ID or FUNCTION_APP_CLIENT_ID env vars not set"
        )
        raise AuthError("Server misconfiguration — contact admin", 500)

    # --- Step 4: Fetch the public key and validate -------------------------
    try:
        public_key = _get_public_key(tenant_id, kid)
    except requests.RequestException as exc:
        raise AuthError(f"Failed to fetch JWKS: {exc}", 503) from exc

    expected_issuer = (
        f"https://sts.windows.net/{tenant_id}/"
    )

    try:
        claims = jwt.decode(
            token,
            key=public_key,
            algorithms=["RS256"],
            audience=audience,
            issuer=expected_issuer,
            options={
                "verify_exp": True,
                "verify_iss": True,
                "verify_aud": True,
            },
        )
    except jwt.ExpiredSignatureError:
        raise AuthError("Token has expired", 401)
    except jwt.InvalidAudienceError:
        raise AuthError("Token audience does not match this API", 401)
    except jwt.InvalidIssuerError:
        raise AuthError("Token issuer is not trusted", 401)
    except jwt.PyJWTError as exc:
        raise AuthError(f"Token validation failed: {exc}", 401)

    logger.info(
        "Token validated for subject: %s", claims.get("sub", "unknown")
    )
    return claims
