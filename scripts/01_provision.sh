#!/usr/bin/env bash
# ==============================================================
#  01_provision.sh — SecureVault Phase 1 & 2
#  Provisions: Entra ID App Registration, Service Principal,
#              Resource Group, Storage Account, Key Vault
#
#  Usage:
#    chmod +x scripts/01_provision.sh
#    ./scripts/01_provision.sh
#
#  Output:
#    Creates .env file (gitignored) with all IDs/URLs
# ==============================================================

set -euo pipefail

# ---- Config — change these if needed -------------------------
APP_NAME="securevault-api"
RESOURCE_GROUP="securevault-rg"
LOCATION="eastus"
STORAGE_ACCOUNT="securevaultstorage$RANDOM"   # must be globally unique
CONTAINER_NAME="documents"
KEYVAULT_NAME="securevault-kv-$RANDOM"         # must be globally unique
# --------------------------------------------------------------

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  SecureVault — Phase 1 & 2 Provisioning         ║"
echo "╚══════════════════════════════════════════════════╝"
echo ""

# Verify az CLI is logged in
if ! az account show > /dev/null 2>&1; then
  echo "❌  Not logged in to Azure CLI. Run: az login"
  exit 1
fi

SUBSCRIPTION_ID=$(az account show --query id -o tsv)
TENANT_ID=$(az account show --query tenantId -o tsv)
echo "✅  Subscription: $SUBSCRIPTION_ID"
echo "✅  Tenant:       $TENANT_ID"
echo ""

# ==============================================================
#  PHASE 1A — Entra ID App Registration (FR-01)
# ==============================================================
echo "📋  [Phase 1] Creating Entra ID App Registration..."

APP_ID=$(az ad app create \
  --display-name "$APP_NAME" \
  --sign-in-audience AzureADMyOrg \
  --query appId \
  -o tsv)

echo "    App Registration ID: $APP_ID"

# Expose an API scope so callers can request tokens for this app
az ad app update \
  --id "$APP_ID" \
  --identifier-uris "api://$APP_ID" \
  --set api.oauth2PermissionScopes="[{\"id\":\"$(python3 -c 'import uuid; print(uuid.uuid4())')\",\"adminConsentDescription\":\"Access SecureVault API\",\"adminConsentDisplayName\":\"Access API\",\"isEnabled\":true,\"type\":\"User\",\"userConsentDescription\":\"Access SecureVault\",\"userConsentDisplayName\":\"Access API\",\"value\":\"access_as_user\"}]" \
  > /dev/null 2>&1 || true   # Non-fatal — scope can be added via portal too

# ==============================================================
#  PHASE 1B — Service Principal (for local dev auth)
# ==============================================================
echo "📋  [Phase 1] Creating Service Principal..."

SP_OUTPUT=$(az ad sp create-for-rbac \
  --name "$APP_NAME-sp" \
  --skip-assignment \
  --output json)

CLIENT_ID=$(echo "$SP_OUTPUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['appId'])")
CLIENT_SECRET=$(echo "$SP_OUTPUT" | python3 -c "import sys,json; d=json.load(sys.stdin); print(d['password'])")

echo "    Service Principal Client ID: $CLIENT_ID"
echo "    ⚠️  Client Secret will be written to .env (gitignored) — DO NOT share"
echo ""

# ==============================================================
#  PHASE 2A — Resource Group
# ==============================================================
echo "📦  [Phase 2] Creating Resource Group..."

az group create \
  --name "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --output none

echo "    Resource Group: $RESOURCE_GROUP ($LOCATION)"

# ==============================================================
#  PHASE 2B — Storage Account + Container (FR-04, FR-07)
# ==============================================================
echo "📦  [Phase 2] Creating Storage Account..."

az storage account create \
  --name "$STORAGE_ACCOUNT" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --sku Standard_LRS \
  --kind StorageV2 \
  --allow-blob-public-access false \
  --output none

STORAGE_ID=$(az storage account show \
  --name "$STORAGE_ACCOUNT" \
  --resource-group "$RESOURCE_GROUP" \
  --query id -o tsv)

echo "    Storage Account: $STORAGE_ACCOUNT (public access DISABLED)"

# Create the documents container
az storage container create \
  --name "$CONTAINER_NAME" \
  --account-name "$STORAGE_ACCOUNT" \
  --auth-mode login \
  --output none

echo "    Container: $CONTAINER_NAME"

# Upload a sample document for testing
echo "Hello from SecureVault — Phase 1 test document" > /tmp/sample.txt
az storage blob upload \
  --account-name "$STORAGE_ACCOUNT" \
  --container-name "$CONTAINER_NAME" \
  --name "sample.txt" \
  --file /tmp/sample.txt \
  --auth-mode login \
  --output none

echo "    Uploaded sample.txt to container"

# ==============================================================
#  PHASE 2C — Key Vault (FR-05, NFR-Security)
# ==============================================================
echo "📦  [Phase 2] Creating Key Vault..."

az keyvault create \
  --name "$KEYVAULT_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --location "$LOCATION" \
  --enable-soft-delete true \
  --enable-purge-protection true \
  --sku standard \
  --output none

VAULT_URL="https://$KEYVAULT_NAME.vault.azure.net/"
echo "    Key Vault: $KEYVAULT_NAME"
echo "    Soft-delete: ENABLED | Purge protection: ENABLED"

# Store a test secret (simulates app config that would otherwise be in env vars)
az keyvault secret set \
  --vault-name "$KEYVAULT_NAME" \
  --name "app-signing-key" \
  --value "sv-$(openssl rand -hex 32)" \
  --output none

echo "    Secret 'app-signing-key' stored in Key Vault"

# ==============================================================
#  Write .env (gitignored)
# ==============================================================
ENV_FILE="$(dirname "$0")/../.env"

cat > "$ENV_FILE" <<EOF
# SecureVault local dev environment — DO NOT COMMIT (gitignored)
# Generated by 01_provision.sh on $(date -u +"%Y-%m-%dT%H:%M:%SZ")

AZURE_TENANT_ID=$TENANT_ID
AZURE_CLIENT_ID=$CLIENT_ID
AZURE_CLIENT_SECRET=$CLIENT_SECRET

AZURE_STORAGE_ACCOUNT_NAME=$STORAGE_ACCOUNT
AZURE_STORAGE_CONTAINER_NAME=$CONTAINER_NAME
AZURE_KEYVAULT_URL=$VAULT_URL

FUNCTION_APP_CLIENT_ID=$APP_ID
RESOURCE_GROUP=$RESOURCE_GROUP
LOCATION=$LOCATION
EOF

echo ""
echo "✅  .env written (gitignored). Contents:"
echo "    AZURE_TENANT_ID=$TENANT_ID"
echo "    AZURE_CLIENT_ID=$CLIENT_ID"
echo "    AZURE_CLIENT_SECRET=<hidden>"
echo "    AZURE_STORAGE_ACCOUNT_NAME=$STORAGE_ACCOUNT"
echo "    AZURE_KEYVAULT_URL=$VAULT_URL"
echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  Phase 1 & 2 complete. Next: 02_deploy_function.sh ║"
echo "╚══════════════════════════════════════════════════╝"
