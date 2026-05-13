#!/usr/bin/env bash
# ==============================================================
#  03_assign_rbac.sh — SecureVault Phase 4
#  Assigns least-privilege RBAC roles to the Function App's
#  Managed Identity, scoped to the specific resource (not sub).
#
#  Roles assigned:
#    Storage Blob Data Reader      → container scope    (FR-07, FR-08)
#    Storage Blob Data Contributor → container scope    (FR-09)
#    Key Vault Secrets User        → vault scope        (FR-05)
#
#  All scoped to RESOURCE level, not subscription (FR-06).
#
#  Usage:
#    source ../.env
#    chmod +x scripts/03_assign_rbac.sh
#    ./scripts/03_assign_rbac.sh
# ==============================================================

set -euo pipefail

ENV_FILE="$(dirname "$0")/../.env"
if [ -f "$ENV_FILE" ]; then
  set -a; source "$ENV_FILE"; set +a
  echo "✅  Loaded .env"
fi

: "${MANAGED_IDENTITY_PRINCIPAL_ID:?Run 02_deploy_function.sh first}"
: "${AZURE_STORAGE_ACCOUNT_NAME:?AZURE_STORAGE_ACCOUNT_NAME not set}"
: "${AZURE_STORAGE_CONTAINER_NAME:?AZURE_STORAGE_CONTAINER_NAME not set}"
: "${AZURE_KEYVAULT_URL:?AZURE_KEYVAULT_URL not set}"
: "${RESOURCE_GROUP:?RESOURCE_GROUP not set}"

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  SecureVault — Phase 4: RBAC Assignments        ║"
echo "╚══════════════════════════════════════════════════╝"
echo ""
echo "  Managed Identity Principal: $MANAGED_IDENTITY_PRINCIPAL_ID"
echo ""

SUBSCRIPTION_ID=$(az account show --query id -o tsv)

# ==============================================================
#  Storage: scope to CONTAINER (narrowest possible)  (FR-06)
# ==============================================================
STORAGE_RESOURCE_ID=$(az storage account show \
  --name "$AZURE_STORAGE_ACCOUNT_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --query id -o tsv)

# Container-level scope (not account, not subscription)
CONTAINER_SCOPE="$STORAGE_RESOURCE_ID/blobServices/default/containers/$AZURE_STORAGE_CONTAINER_NAME"

echo "📋  Assigning 'Storage Blob Data Reader' to Managed Identity..."
echo "    Scope: $CONTAINER_SCOPE"

az role assignment create \
  --assignee-object-id "$MANAGED_IDENTITY_PRINCIPAL_ID" \
  --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Reader" \
  --scope "$CONTAINER_SCOPE" \
  --output none

echo "    ✅  Storage Blob Data Reader assigned"

echo ""
echo "📋  Assigning 'Storage Blob Data Contributor' to Managed Identity..."
echo "    Scope: $CONTAINER_SCOPE (same container scope — least-privilege)"

az role assignment create \
  --assignee-object-id "$MANAGED_IDENTITY_PRINCIPAL_ID" \
  --assignee-principal-type ServicePrincipal \
  --role "Storage Blob Data Contributor" \
  --scope "$CONTAINER_SCOPE" \
  --output none

echo "    ✅  Storage Blob Data Contributor assigned"

# ==============================================================
#  Key Vault: scope to VAULT (not subscription)  (FR-06)
# ==============================================================
KEYVAULT_NAME=$(echo "$AZURE_KEYVAULT_URL" | sed 's|https://||' | sed 's|\.vault\.azure\.net/||')

KEYVAULT_RESOURCE_ID=$(az keyvault show \
  --name "$KEYVAULT_NAME" \
  --resource-group "$RESOURCE_GROUP" \
  --query id -o tsv)

echo ""
echo "📋  Assigning 'Key Vault Secrets User' to Managed Identity..."
echo "    Scope: $KEYVAULT_RESOURCE_ID"

az role assignment create \
  --assignee-object-id "$MANAGED_IDENTITY_PRINCIPAL_ID" \
  --assignee-principal-type ServicePrincipal \
  --role "Key Vault Secrets User" \
  --scope "$KEYVAULT_RESOURCE_ID" \
  --output none

echo "    ✅  Key Vault Secrets User assigned"

# ==============================================================
#  Verify assignments (shows them in portal-compatible format)
# ==============================================================
echo ""
echo "🔍  Verifying role assignments for Managed Identity..."
az role assignment list \
  --assignee "$MANAGED_IDENTITY_PRINCIPAL_ID" \
  --query "[].{Role:roleDefinitionName, Scope:scope}" \
  --output table

echo ""
echo "╔══════════════════════════════════════════════════╗"
echo "║  Phase 4 complete.                              ║"
echo "║  ✅  2 storage roles + 1 Key Vault role         ║"
echo "║  All scoped to resource level (least-privilege)  ║"
echo "║  Next: 04_test_endpoints.sh                     ║"
echo "╚══════════════════════════════════════════════════╝"
