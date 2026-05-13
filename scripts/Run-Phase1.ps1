# ==============================================================
#  Run-Phase1.ps1 - SecureVault Phase 1 & 2 (PowerShell)
#  Provisions: Entra ID App Registration, Service Principal,
#              Resource Group, Storage Account, Key Vault
# ==============================================================

$ErrorActionPreference = "Stop"

# ---- Config --------------------------------------------------
$APP_NAME        = "securevault-api"
$RESOURCE_GROUP  = "securevault-rg"
$LOCATION        = "eastus"
$RAND            = Get-Random -Minimum 1000 -Maximum 9999
$STORAGE_ACCOUNT = "svaultstorage$RAND"
$CONTAINER_NAME  = "documents"
$KEYVAULT_NAME   = "svault-kv-$RAND"
# --------------------------------------------------------------

Write-Host ""
Write-Host "=================================================" -ForegroundColor Cyan
Write-Host "  SecureVault - Phase 1 and 2 Provisioning" -ForegroundColor Cyan
Write-Host "=================================================" -ForegroundColor Cyan
Write-Host ""

$account         = az account show | ConvertFrom-Json
$SUBSCRIPTION_ID = $account.id
$TENANT_ID       = $account.tenantId
$USER_OID        = (az ad signed-in-user show --query id -o tsv).Trim()

Write-Host "[OK] Subscription: $SUBSCRIPTION_ID" -ForegroundColor Green
Write-Host "[OK] Tenant:       $TENANT_ID" -ForegroundColor Green
Write-Host "[OK] User OID:     $USER_OID" -ForegroundColor Green
Write-Host ""

# ==============================================================
#  PHASE 1A - Entra ID App Registration (FR-01)
# ==============================================================
Write-Host "[Phase 1] Creating Entra ID App Registration..." -ForegroundColor Yellow

$APP_ID = (az ad app create `
    --display-name $APP_NAME `
    --sign-in-audience AzureADMyOrg `
    --query appId `
    -o tsv).Trim()

Write-Host "    App Registration ID: $APP_ID" -ForegroundColor Green

# ==============================================================
#  PHASE 1B - Service Principal (for local dev auth)
# ==============================================================
Write-Host "[Phase 1] Creating Service Principal..." -ForegroundColor Yellow

$SP_JSON = az ad sp create-for-rbac `
    --name "$APP_NAME-sp" `
    --output json | ConvertFrom-Json

$CLIENT_ID     = $SP_JSON.appId
$CLIENT_SECRET = $SP_JSON.password

Write-Host "    Service Principal Client ID: $CLIENT_ID" -ForegroundColor Green
Write-Host "    [!] Client Secret will be written to .env (gitignored)" -ForegroundColor Yellow
Write-Host ""

# ==============================================================
#  PHASE 2A - Resource Group
# ==============================================================
Write-Host "[Phase 2] Creating Resource Group: $RESOURCE_GROUP..." -ForegroundColor Yellow

az group create `
    --name $RESOURCE_GROUP `
    --location $LOCATION `
    --output none

Write-Host "    Resource Group: $RESOURCE_GROUP ($LOCATION)" -ForegroundColor Green

# ==============================================================
#  PHASE 2B - Storage Account + Container (FR-04, FR-07)
# ==============================================================
Write-Host "[Phase 2] Creating Storage Account: $STORAGE_ACCOUNT..." -ForegroundColor Yellow

az storage account create `
    --name $STORAGE_ACCOUNT `
    --resource-group $RESOURCE_GROUP `
    --location $LOCATION `
    --sku Standard_LRS `
    --kind StorageV2 `
    --allow-blob-public-access false `
    --output none

Write-Host "    Storage Account: $STORAGE_ACCOUNT (public access DISABLED)" -ForegroundColor Green

# Create documents container
az storage container create `
    --name $CONTAINER_NAME `
    --account-name $STORAGE_ACCOUNT `
    --auth-mode key `
    --output none

Write-Host "    Container '$CONTAINER_NAME' created" -ForegroundColor Green

# Upload a sample document for testing
$sampleContent = "Hello from SecureVault - test document created $(Get-Date -Format 'u')"
$tmpFile       = "$env:TEMP\securevault_sample.txt"
Set-Content -Path $tmpFile -Value $sampleContent -Encoding UTF8

az storage blob upload `
    --account-name $STORAGE_ACCOUNT `
    --container-name $CONTAINER_NAME `
    --name "sample.txt" `
    --file $tmpFile `
    --auth-mode key `
    --overwrite `
    --output none

Write-Host "    Uploaded sample.txt to container" -ForegroundColor Green

# ==============================================================
#  PHASE 2C - Key Vault (FR-05, NFR-Security)
# ==============================================================
Write-Host "[Phase 2] Creating Key Vault: $KEYVAULT_NAME..." -ForegroundColor Yellow

az keyvault create `
    --name $KEYVAULT_NAME `
    --resource-group $RESOURCE_GROUP `
    --location $LOCATION `
    --enable-purge-protection true `
    --enable-rbac-authorization true `
    --sku standard `
    --output none

$VAULT_URL = "https://$KEYVAULT_NAME.vault.azure.net/"
$VAULT_ID  = (az keyvault show --name $KEYVAULT_NAME --resource-group $RESOURCE_GROUP --query id -o tsv).Trim()
Write-Host "    Key Vault: $KEYVAULT_NAME" -ForegroundColor Green
Write-Host "    Purge protection ENABLED | Azure RBAC ENABLED" -ForegroundColor Green

# Assign Secrets Officer role to admin to allow writing secrets
Write-Host "    Assigning 'Key Vault Secrets Officer' to admin user to set secrets..." -ForegroundColor Yellow
az role assignment create `
    --assignee-object-id $USER_OID `
    --assignee-principal-type User `
    --role "Key Vault Secrets Officer" `
    --scope $VAULT_ID `
    --output none

Write-Host "    Waiting 15s for RBAC to propagate..." -ForegroundColor Gray
Start-Sleep -Seconds 15

# Store a randomly generated signing key secret
$chars      = ([char[]]'abcdefghijklmnopqrstuvwxyz0123456789')
$signingKey = "sv-" + (-join (1..32 | ForEach-Object { $chars | Get-Random }))

az keyvault secret set `
    --vault-name $KEYVAULT_NAME `
    --name "app-signing-key" `
    --value $signingKey `
    --output none

Write-Host "    Secret 'app-signing-key' stored in Key Vault" -ForegroundColor Green

# ==============================================================
#  Write .env (gitignored)
# ==============================================================
$envPath    = Join-Path (Join-Path $PSScriptRoot "..") ".env"
$timestamp  = Get-Date -Format 'u'
$envContent = @"
# SecureVault local dev environment - DO NOT COMMIT (gitignored)
# Generated by Run-Phase1.ps1 on $timestamp

AZURE_TENANT_ID=$TENANT_ID
AZURE_CLIENT_ID=$CLIENT_ID
AZURE_CLIENT_SECRET=$CLIENT_SECRET

AZURE_STORAGE_ACCOUNT_NAME=$STORAGE_ACCOUNT
AZURE_STORAGE_CONTAINER_NAME=$CONTAINER_NAME
AZURE_KEYVAULT_URL=$VAULT_URL

FUNCTION_APP_CLIENT_ID=$APP_ID
RESOURCE_GROUP=$RESOURCE_GROUP
LOCATION=$LOCATION
"@

Set-Content -Path $envPath -Value $envContent -Encoding UTF8

Write-Host ""
Write-Host "[OK] .env written (gitignored):" -ForegroundColor Green
Write-Host "     AZURE_TENANT_ID      = $TENANT_ID"
Write-Host "     AZURE_CLIENT_ID      = $CLIENT_ID"
Write-Host "     AZURE_CLIENT_SECRET  = <hidden>"
Write-Host "     STORAGE_ACCOUNT      = $STORAGE_ACCOUNT"
Write-Host "     KEYVAULT_URL         = $VAULT_URL"
Write-Host ""
Write-Host "=================================================" -ForegroundColor Cyan
Write-Host "  Phase 1 and 2 COMPLETE!" -ForegroundColor Green
Write-Host "  Next: powershell -ExecutionPolicy Bypass -File scripts\Run-Phase2.ps1" -ForegroundColor Cyan
Write-Host "=================================================" -ForegroundColor Cyan
