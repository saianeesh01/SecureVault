# ==============================================================
#  Run-Phase3.ps1  SecureVault Phase 4 (PowerShell)
#  Assigns RBAC roles to Managed Identity at resource scope
# ==============================================================

$ErrorActionPreference = "Stop"

# Load .env
$envPath = Join-Path (Join-Path $PSScriptRoot "..") ".env"
if (Test-Path $envPath) {
    Get-Content $envPath | Where-Object { $_ -match "^\s*[^#]" } | ForEach-Object {
        $parts = $_ -split "=", 2
        if ($parts.Count -eq 2) {
            [System.Environment]::SetEnvironmentVariable($parts[0].Trim(), $parts[1].Trim(), "Process")
        }
    }
    Write-Host "  Loaded .env" -ForegroundColor Green
}

$PRINCIPAL_ID    = $env:MANAGED_IDENTITY_PRINCIPAL_ID
$STORAGE_ACCOUNT = $env:AZURE_STORAGE_ACCOUNT_NAME
$CONTAINER_NAME  = $env:AZURE_STORAGE_CONTAINER_NAME
$RESOURCE_GROUP  = $env:RESOURCE_GROUP
$KEYVAULT_URL    = $env:AZURE_KEYVAULT_URL
$KEYVAULT_NAME   = ($KEYVAULT_URL -replace "https://","" -replace "\.vault\.azure\.net/","")

if (-not $PRINCIPAL_ID) {
    Write-Host "  MANAGED_IDENTITY_PRINCIPAL_ID not found  run Run-Phase2.ps1 first" -ForegroundColor Red
    exit 1
}

Write-Host ""
Write-Host "" -ForegroundColor Cyan
Write-Host "  SecureVault  Phase 4: RBAC Assignments        " -ForegroundColor Cyan
Write-Host "" -ForegroundColor Cyan
Write-Host ""
Write-Host "  Managed Identity Principal ID: $PRINCIPAL_ID" -ForegroundColor White
Write-Host ""

# ==============================================================
#  Storage container scope (narrowest level)
# ==============================================================
$STORAGE_ID = az storage account show `
    --name $STORAGE_ACCOUNT `
    --resource-group $RESOURCE_GROUP `
    --query id -o tsv

$CONTAINER_SCOPE = "$STORAGE_ID/blobServices/default/containers/$CONTAINER_NAME"

Write-Host "  Assigning 'Storage Blob Data Reader'..." -ForegroundColor Yellow
Write-Host "    Scope: container '$CONTAINER_NAME' (not subscription)" -ForegroundColor Gray

az role assignment create `
    --assignee-object-id $PRINCIPAL_ID `
    --assignee-principal-type ServicePrincipal `
    --role "Storage Blob Data Reader" `
    --scope $CONTAINER_SCOPE `
    --output none

Write-Host "     Storage Blob Data Reader assigned" -ForegroundColor Green

Write-Host ""
Write-Host "  Assigning 'Storage Blob Data Contributor'..." -ForegroundColor Yellow
Write-Host "    Scope: storage account (required for User Delegation Keys)" -ForegroundColor Gray

az role assignment create `
    --assignee-object-id $PRINCIPAL_ID `
    --assignee-principal-type ServicePrincipal `
    --role "Storage Blob Data Contributor" `
    --scope $STORAGE_ID `
    --output none

Write-Host "     Storage Blob Data Contributor assigned" -ForegroundColor Green

# ==============================================================
#  Key Vault scope (vault level, not subscription)
# ==============================================================
$KV_ID = az keyvault show `
    --name $KEYVAULT_NAME `
    --resource-group $RESOURCE_GROUP `
    --query id -o tsv

Write-Host ""
Write-Host "  Assigning 'Key Vault Secrets User'..." -ForegroundColor Yellow
Write-Host "    Scope: vault '$KEYVAULT_NAME' (not subscription)" -ForegroundColor Gray

az role assignment create `
    --assignee-object-id $PRINCIPAL_ID `
    --assignee-principal-type ServicePrincipal `
    --role "Key Vault Secrets User" `
    --scope $KV_ID `
    --output none

Write-Host "     Key Vault Secrets User assigned" -ForegroundColor Green

# ==============================================================
#  Verify all 3 assignments
# ==============================================================
Write-Host ""
Write-Host "  Verifying role assignments:" -ForegroundColor Yellow

az role assignment list `
    --assignee $PRINCIPAL_ID `
    --query "[].{Role:roleDefinitionName, Scope:scope}" `
    --output table

Write-Host ""
Write-Host "" -ForegroundColor Cyan
Write-Host "   Phase 4 complete! 3 roles assigned          " -ForegroundColor Cyan
Write-Host "  All scoped to resource (least-privilege )     " -ForegroundColor Cyan
Write-Host "  Next: .\scripts\Run-Phase4.ps1                 " -ForegroundColor Cyan
Write-Host "" -ForegroundColor Cyan
