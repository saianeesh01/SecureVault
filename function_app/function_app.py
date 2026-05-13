"""
function_app.py — SecureVault Azure Functions API
===================================================
Three HTTP endpoints for authenticated document management.

Authentication model (two paths):

  Path A  — Inbound caller → Function App
    Caller acquires an Entra ID JWT (client credentials or device code flow)
    and presents it as 'Authorization: Bearer <token>'.
    auth.py validates the token. No token → 401.

  Path B  — Function App → Azure (Blob Storage + Key Vault)
    Uses DefaultAzureCredential which automatically selects:
      - In Azure:  System-assigned Managed Identity  (no secrets!)
      - Locally:   Service Principal from env vars   (.env, gitignored)
    Zero connection strings. Zero passwords. Zero secrets in code.

Endpoints:
  GET  /api/documents               → list all blobs in container  (FR-07)
  GET  /api/documents/{filename}    → time-limited SAS URL          (FR-08)
  POST /api/documents               → upload a file                 (FR-09)
"""

import json
import logging
import os
from datetime import datetime, timedelta, timezone

import azure.functions as func
from azure.identity import DefaultAzureCredential
from azure.keyvault.secrets import SecretClient
from azure.storage.blob import (
    BlobServiceClient,
    BlobSasPermissions,
    generate_blob_sas,
    UserDelegationKey,
)

from auth import AuthError, validate_token

# ---------------------------------------------------------------------------
# Logging
# ---------------------------------------------------------------------------
logging.basicConfig(level=logging.INFO)
logger = logging.getLogger(__name__)

# ---------------------------------------------------------------------------
# Azure Function App (v2 programming model)
# ---------------------------------------------------------------------------
app = func.FunctionApp(http_auth_level=func.AuthLevel.ANONYMOUS)
# NOTE: auth_level=ANONYMOUS because WE handle auth manually via Entra ID
# tokens. Azure Functions built-in auth keys are NOT used here.

# ---------------------------------------------------------------------------
# Credential + client factory
# ---------------------------------------------------------------------------

def _get_credential() -> DefaultAzureCredential:
    """
    Returns DefaultAzureCredential.

    In Azure (production):  Automatically uses the Function App's
    system-assigned Managed Identity — no env vars needed.

    Locally (development):  Falls back to Service Principal env vars:
      AZURE_TENANT_ID, AZURE_CLIENT_ID, AZURE_CLIENT_SECRET
    These live in a gitignored .env file and are never committed.
    """
    return DefaultAzureCredential()


def _get_blob_service_client() -> BlobServiceClient:
    """Blob client authenticated via Managed Identity / Service Principal."""
    account_name = os.environ["AZURE_STORAGE_ACCOUNT_NAME"]
    account_url = f"https://{account_name}.blob.core.windows.net"
    return BlobServiceClient(
        account_url=account_url,
        credential=_get_credential(),
    )


def _get_keyvault_secret(secret_name: str) -> str:
    """
    Retrieve a secret from Key Vault using Managed Identity.
    The Function's managed identity must have 'Key Vault Secrets User' role.
    No secret value ever touches an environment variable.
    """
    vault_url = os.environ["AZURE_KEYVAULT_URL"]
    client = SecretClient(vault_url=vault_url, credential=_get_credential())
    secret = client.get_secret(secret_name)
    logger.info("Retrieved secret '%s' from Key Vault", secret_name)
    return secret.value


def _json_response(body: dict, status_code: int = 200) -> func.HttpResponse:
    """Helper to return a JSON HTTP response."""
    return func.HttpResponse(
        body=json.dumps(body, default=str),
        status_code=status_code,
        mimetype="application/json",
    )


# ---------------------------------------------------------------------------
# Endpoint: GET /api/documents — list all blobs  (FR-07)
# ---------------------------------------------------------------------------

@app.route(route="documents", methods=["GET"])
def list_documents(req: func.HttpRequest) -> func.HttpResponse:
    """
    List all blobs in the documents container.

    Requires:   Authorization: Bearer <valid-entra-id-token>
    Returns:    JSON array of blob metadata objects
    Errors:     401 if token missing/invalid
    """
    # --- Authenticate ---------------------------------------------------------
    try:
        claims = validate_token(req.headers.get("Authorization"))
    except AuthError as exc:
        return _json_response({"error": exc.message}, exc.status_code)

    logger.info("Listing documents for caller: %s", claims.get("sub"))

    try:
        # --- Access Blob Storage via Managed Identity -------------------------
        blob_client = _get_blob_service_client()
        container_name = os.environ["AZURE_STORAGE_CONTAINER_NAME"]
        container = blob_client.get_container_client(container_name)

        blobs = []
        for blob in container.list_blobs():
            blobs.append({
                "name": blob.name,
                "size_bytes": blob.size,
                "last_modified": blob.last_modified,
                "content_type": blob.content_settings.content_type,
            })

        # --- Read a config value from Key Vault (demonstrates FR-05) ----------
        # In a real system this might be an API signing key or tenant config.
        # Here we simply surface the secret name in the response metadata.
        try:
            _ = _get_keyvault_secret("app-signing-key")
            kv_status = "ok"
        except Exception as kv_exc:  # noqa: BLE001
            logger.warning("Key Vault read failed: %s", kv_exc)
            kv_status = "unavailable"

        return _json_response({
            "caller": claims.get("sub"),
            "container": container_name,
            "document_count": len(blobs),
            "documents": blobs,
            "key_vault_status": kv_status,
        })

    except Exception as exc:  # noqa: BLE001
        logger.exception("Failed to list documents")
        return _json_response({"error": str(exc)}, 500)


# ---------------------------------------------------------------------------
# Endpoint: GET /api/documents/{filename} — SAS download URL  (FR-08)
# ---------------------------------------------------------------------------

@app.route(route="documents/{filename}", methods=["GET"])
def get_document(req: func.HttpRequest) -> func.HttpResponse:
    """
    Generate a time-limited SAS URL for direct blob download.

    The SAS URL is valid for 30 minutes and is scoped to a single blob.
    This uses a User Delegation Key — meaning the SAS is backed by the
    Function's Managed Identity, not a storage account key.

    Requires:   Authorization: Bearer <valid-entra-id-token>
    Returns:    JSON { sas_url, expires_at, filename }
    Errors:     401 if token missing/invalid, 404 if blob not found
    """
    try:
        claims = validate_token(req.headers.get("Authorization"))
    except AuthError as exc:
        return _json_response({"error": exc.message}, exc.status_code)

    filename = req.route_params.get("filename")
    if not filename:
        return _json_response({"error": "filename is required"}, 400)

    logger.info(
        "Generating SAS URL for '%s', caller: %s", filename, claims.get("sub")
    )

    try:
        account_name = os.environ["AZURE_STORAGE_ACCOUNT_NAME"]
        container_name = os.environ["AZURE_STORAGE_CONTAINER_NAME"]
        credential = _get_credential()
        account_url = f"https://{account_name}.blob.core.windows.net"

        # Verify the blob exists first
        blob_service = BlobServiceClient(
            account_url=account_url, credential=credential
        )
        container_client = blob_service.get_container_client(container_name)
        blob_client = container_client.get_blob_client(filename)

        if not blob_client.exists():
            return _json_response({"error": f"'{filename}' not found"}, 404)

        # Request a User Delegation Key from Azure (backed by Managed Identity)
        # This avoids using the storage account key entirely.
        now = datetime.now(timezone.utc)
        expiry = now + timedelta(minutes=30)

        user_delegation_key: UserDelegationKey = (
            blob_service.get_user_delegation_key(
                key_start_time=now,
                key_expiry_time=expiry,
            )
        )

        sas_token = generate_blob_sas(
            account_name=account_name,
            container_name=container_name,
            blob_name=filename,
            user_delegation_key=user_delegation_key,
            permission=BlobSasPermissions(read=True),
            expiry=expiry,
        )

        sas_url = f"{account_url}/{container_name}/{filename}?{sas_token}"

        return _json_response({
            "filename": filename,
            "sas_url": sas_url,
            "expires_at": expiry.isoformat(),
            "valid_minutes": 30,
            "caller": claims.get("sub"),
        })

    except Exception as exc:  # noqa: BLE001
        logger.exception("Failed to generate SAS URL for '%s'", filename)
        return _json_response({"error": str(exc)}, 500)


# ---------------------------------------------------------------------------
# Endpoint: POST /api/documents — upload a file  (FR-09)
# ---------------------------------------------------------------------------

@app.route(route="documents", methods=["POST"])
def upload_document(req: func.HttpRequest) -> func.HttpResponse:
    """
    Upload a file to Blob Storage.

    The Function's Managed Identity must have 'Storage Blob Data Contributor'
    role on the container (in addition to 'Storage Blob Data Reader').

    Requires:   Authorization: Bearer <valid-entra-id-token>
                Request body: raw file bytes
                Query param:  ?filename=<desired-blob-name>
    Returns:    JSON { message, filename, size_bytes }
    Errors:     401 if token missing/invalid, 400 if filename missing
    """
    try:
        claims = validate_token(req.headers.get("Authorization"))
    except AuthError as exc:
        return _json_response({"error": exc.message}, exc.status_code)

    filename = req.params.get("filename")
    if not filename:
        return _json_response(
            {"error": "Query parameter 'filename' is required"}, 400
        )

    body = req.get_body()
    if not body:
        return _json_response({"error": "Request body (file content) is required"}, 400)

    logger.info(
        "Uploading '%s' (%d bytes), caller: %s",
        filename, len(body), claims.get("sub"),
    )

    try:
        blob_client = _get_blob_service_client()
        container_name = os.environ["AZURE_STORAGE_CONTAINER_NAME"]
        container = blob_client.get_container_client(container_name)
        blob = container.get_blob_client(filename)

        blob.upload_blob(body, overwrite=True)

        return _json_response(
            {
                "message": "Document uploaded successfully",
                "filename": filename,
                "size_bytes": len(body),
                "container": container_name,
                "uploaded_by": claims.get("sub"),
            },
            status_code=201,
        )

    except Exception as exc:  # noqa: BLE001
        logger.exception("Failed to upload '%s'", filename)
        return _json_response({"error": str(exc)}, 500)
