# ==============================================================
#  Run-Phase2.ps1  SecureVault Phase 3 (PowerShell)
#  Creates Function App, enables Managed Identity, deploys code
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
} else {
    Write-Host "  .env not found  run Run-Phase1.ps1 first" -ForegroundColor Red
    exit 1
}

$RESOURCE_GROUP       = $env:RESOURCE_GROUP
$LOCATION             = $env:LOCATION
$STORAGE_ACCOUNT      = $env:AZURE_STORAGE_ACCOUNT_NAME
$KEYVAULT_URL         = $env:AZURE_KEYVAULT_URL
$FUNCTION_APP_CLIENT  = $env:FUNCTION_APP_CLIENT_ID
$TENANT_ID            = $env:AZURE_TENANT_ID
$CONTAINER_NAME       = $env:AZURE_STORAGE_CONTAINER_NAME

$RAND              = Get-Random -Minimum 1000 -Maximum 9999
$FUNCTION_APP_NAME = "securevault-func-$RAND"

Write-Host ""
Write-Host "" -ForegroundColor Cyan
Write-Host "  SecureVault  Phase 3: Deploy Function App     " -ForegroundColor Cyan
Write-Host "" -ForegroundColor Cyan
Write-Host ""

# ==============================================================
#  Create Function App (Consumption plan  free tier)
# ==============================================================
Write-Host "  Creating Function App: $FUNCTION_APP_NAME..." -ForegroundColor Yellow

az functionapp create `
    --name $FUNCTION_APP_NAME `
    --resource-group $RESOURCE_GROUP `
    --consumption-plan-location $LOCATION `
    --runtime python `
    --runtime-version "3.11" `
    --functions-version 4 `
    --storage-account $STORAGE_ACCOUNT `
    --os-type Linux `
    --output none

Write-Host "     Function App created (Consumption plan, Python 3.11)" -ForegroundColor Green

# ==============================================================
#  Enable System-assigned Managed Identity (FR-03)
# ==============================================================
Write-Host "  Enabling system-assigned Managed Identity..." -ForegroundColor Yellow

$identityJson = az functionapp identity assign `
    --name $FUNCTION_APP_NAME `
    --resource-group $RESOURCE_GROUP `
    --identities "[system]" `
    --output json | ConvertFrom-Json

$PRINCIPAL_ID = $identityJson.principalId
Write-Host "     Managed Identity Principal ID: $PRINCIPAL_ID" -ForegroundColor Green
Write-Host "    Visible in Entra ID  Enterprise Applications" -ForegroundColor Gray

# ==============================================================
#  Configure app settings (no secrets)
# ==============================================================
Write-Host "   Setting application settings..." -ForegroundColor Yellow

az functionapp config appsettings set `
    --name $FUNCTION_APP_NAME `
    --resource-group $RESOURCE_GROUP `
    --settings `
        "AZURE_STORAGE_ACCOUNT_NAME=$STORAGE_ACCOUNT" `
        "AZURE_STORAGE_CONTAINER_NAME=$CONTAINER_NAME" `
        "AZURE_KEYVAULT_URL=$KEYVAULT_URL" `
        "FUNCTION_APP_CLIENT_ID=$FUNCTION_APP_CLIENT" `
        "AZURE_TENANT_ID=$TENANT_ID" `
    --output none

Write-Host "     App settings configured (no secrets in settings)" -ForegroundColor Green

# ==============================================================
#  Save PRINCIPAL_ID and FUNCTION_APP_NAME to .env
# ==============================================================
Add-Content -Path $envPath -Value "MANAGED_IDENTITY_PRINCIPAL_ID=$PRINCIPAL_ID"
Add-Content -Path $envPath -Value "FUNCTION_APP_NAME=$FUNCTION_APP_NAME"

# ==============================================================
#  Deploy function code
# ==============================================================
Write-Host "  Deploying function code (this takes 2-3 minutes)..." -ForegroundColor Yellow

$funcDir = Join-Path (Join-Path $PSScriptRoot "..") "function_app"
Push-Location $funcDir

# Check if func CLI is available
$funcAvailable = Get-Command func -ErrorAction SilentlyContinue
if ($funcAvailable) {
    func azure functionapp publish $FUNCTION_APP_NAME --python --build remote
    Write-Host "     Function deployed via Azure Functions Core Tools" -ForegroundColor Green
} else {
    Write-Host "      Azure Functions Core Tools (func) not found." -ForegroundColor Yellow
    Write-Host "    Deploying via zip deploy instead..." -ForegroundColor Yellow

    # Create a zip of the function app
    $zipPath = "$env:TEMP\securevault-func.zip"
    Compress-Archive -Path "$funcDir\*" -DestinationPath $zipPath -Force

    az functionapp deployment source config-zip `
        --name $FUNCTION_APP_NAME `
        --resource-group $RESOURCE_GROUP `
        --src $zipPath `
        --output none

    Write-Host "     Function deployed via zip deploy" -ForegroundColor Green
}

Pop-Location

$FUNCTION_HOST = az functionapp show `
    --name $FUNCTION_APP_NAME `
    --resource-group $RESOURCE_GROUP `
    --query defaultHostName -o tsv

Write-Host ""
Write-Host "  Function App URL: https://$FUNCTION_HOST/api" -ForegroundColor Green
Write-Host ""
Write-Host "" -ForegroundColor Cyan
Write-Host "   Phase 3 complete!                           " -ForegroundColor Cyan
Write-Host "  Next: .\scripts\Run-Phase3.ps1                 " -ForegroundColor Cyan
Write-Host "" -ForegroundColor Cyan
