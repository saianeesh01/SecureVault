#!/usr/bin/env bash
# ==============================================================
#  02_deploy_function.sh — SecureVault Phase 3
#  Creates the Azure Function App, enables system-assigned
#  Managed Identity, and deploys the Python code.
#
#  Prerequisites:
#    - 01_provision.sh has been run (.env exists)
#    - Azure Functions Core Tools installed: npm i -g azure-functions-core-tools@4
#    - Python 3.11 installed
#
#  Usage:
#    source ../.env   # or set env vars manually
#    chmod +x scripts/02_deploy_function.sh
#    ./scripts/02_deploy_function.sh
# ==============================================================

set -euo pipefail

# Load .env if present
ENV_FILE="$(dirname "$0")/../.env"
if [ -f "$ENV_FILE" ]; then
  set -a
  source "$ENV_FILE"
  set +a
  echo "✅  Loaded .env"
fi

# Validate required vars
: "${RESOURCE_GROUP:?RESOURCE_GROUP not set}"
: "${LOCATION:?LOCATION not set}"
: "${AZURE_STORAGE_ACCOUNT_NAME:?AZURE_STORAGE_ACCOUNT_NAME not set}"
: "${AZURE_KEYVAULT_URL:?AZURE_KEYVAULT_URL not set}"
: "${FUNCTION_APP_CLIENT_ID:?FUNCTION_APP_CLIENT_ID not set}"
: "${AZURE_TENANT_ID:?AZURE_TENANT_ID not set}"

FUNCTION_APP_NAME="${FUNCTION_APP_NAME:-securevault-func-$RANDOM}"
APP_SERVICE_PLAN="securevault-plan"

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  SecureVault — Phase 3: Deploy Function App     ║"
echo "╚══════════════════════════════════════════════════╝"
echo ""

# ==============================================================
#  Create Function App (Consumption plan — free tier)
# ==============================================================
echo "🚀  Creating Function App: $FUNCTION_APP_NAME..."

az functionapp create \
  --name "$FUNCTION_APP_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --consumption-plan-location "$LOCATION" \
  --runtime python \
  --runtime-version 3.11 \
  --functions-version 4 \
  --storage-account "$AZURE_STORAGE_ACCOUNT_NAME" \
  --os-type Linux \
  --output none

echo "    Function App created (Consumption plan, Python 3.11)"

# ==============================================================
#  Enable System-assigned Managed Identity (FR-03)
# ==============================================================
echo "🔐  Enabling system-assigned Managed Identity..."

IDENTITY_OUTPUT=$(az functionapp identity assign \
  --name "$FUNCTION_APP_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --identities [system] \
  --output json)

MANAGED_IDENTITY_PRINCIPAL_ID=$(echo "$IDENTITY_OUTPUT" | python3 -c \
  "import sys,json; print(json.load(sys.stdin)['principalId'])")

echo "    Managed Identity Principal ID: $MANAGED_IDENTITY_PRINCIPAL_ID"
echo "    ✅  Identity visible in Entra ID → Enterprise Applications"

# Save for Phase 4 script
echo "MANAGED_IDENTITY_PRINCIPAL_ID=$MANAGED_IDENTITY_PRINCIPAL_ID" >> "$ENV_FILE"
echo "FUNCTION_APP_NAME=$FUNCTION_APP_NAME" >> "$ENV_FILE"

# ==============================================================
#  Configure app settings (env vars — NO secrets here)
# ==============================================================
echo "⚙️   Configuring application settings..."

az functionapp config appsettings set \
  --name "$FUNCTION_APP_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --settings \
    "AZURE_STORAGE_ACCOUNT_NAME=$AZURE_STORAGE_ACCOUNT_NAME" \
    "AZURE_STORAGE_CONTAINER_NAME=${AZURE_STORAGE_CONTAINER_NAME:-documents}" \
    "AZURE_KEYVAULT_URL=$AZURE_KEYVAULT_URL" \
    "FUNCTION_APP_CLIENT_ID=$FUNCTION_APP_CLIENT_ID" \
    "AZURE_TENANT_ID=$AZURE_TENANT_ID" \
  --output none

echo "    App settings configured (no secrets — Managed Identity handles auth)"

# ==============================================================
#  Deploy function code
# ==============================================================
echo "📦  Deploying function code..."
FUNCTION_DIR="$(dirname "$0")/../function_app"

cd "$FUNCTION_DIR"
pip install -r requirements.txt --target=".python_packages/lib/site-packages" -q

func azure functionapp publish "$FUNCTION_APP_NAME" \
  --python \
  --build remote

echo ""
echo "✅  Function deployed!"

FUNCTION_URL=$(az functionapp show \
  --name "$FUNCTION_APP_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --query defaultHostName -o tsv)

echo "    Base URL: https://$FUNCTION_URL/api"
echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  Phase 3 complete. Next: 03_assign_rbac.sh      ║"
echo "╚══════════════════════════════════════════════════╝"
