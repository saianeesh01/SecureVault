# ==============================================================
#  Run-Phase4.ps1 - SecureVault Phase 5 (PowerShell)
#  Acquires Entra ID token and tests all 3 API endpoints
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
    Write-Host "[OK] Loaded .env" -ForegroundColor Green
}

$TENANT_ID     = $env:AZURE_TENANT_ID
$CLIENT_ID     = $env:AZURE_CLIENT_ID
$CLIENT_SECRET = $env:AZURE_CLIENT_SECRET
$APP_CLIENT_ID = $env:FUNCTION_APP_CLIENT_ID
$FUNC_NAME     = $env:FUNCTION_APP_NAME

$BASE_URL = "https://$FUNC_NAME.azurewebsites.net/api"
$PASS = 0; $FAIL = 0

Write-Host ""
Write-Host "=================================================" -ForegroundColor Cyan
Write-Host "  SecureVault - Phase 5: Endpoint Tests" -ForegroundColor Cyan
Write-Host "=================================================" -ForegroundColor Cyan
Write-Host ""
Write-Host "  API Base URL: $BASE_URL" -ForegroundColor White
Write-Host ""

# ==============================================================
#  Acquire Entra ID token (Client Credentials flow)
# ==============================================================
Write-Host "[*] Acquiring Entra ID token (client credentials)..." -ForegroundColor Yellow

$tokenBody = @{
    grant_type    = "client_credentials"
    client_id     = $CLIENT_ID
    client_secret = $CLIENT_SECRET
    scope         = "api://$APP_CLIENT_ID/.default"
}

try {
    $tokenResponse = Invoke-RestMethod `
        -Uri "https://login.microsoftonline.com/$TENANT_ID/oauth2/v2.0/token" `
        -Method POST `
        -Body $tokenBody `
        -ContentType "application/x-www-form-urlencoded"

    $ACCESS_TOKEN = $tokenResponse.access_token
    Write-Host "    [OK] Token acquired (expires in $($tokenResponse.expires_in)s)" -ForegroundColor Green
} catch {
    Write-Host "    [FAIL] Failed to acquire token: $_" -ForegroundColor Red
    exit 1
}

$headers = @{ Authorization = "Bearer $ACCESS_TOKEN" }

function Test-Endpoint($label, $method, $url, $extraHeaders = @{}, $body = $null) {
    try {
        $params = @{
            Uri     = $url
            Method  = $method
            Headers = $headers + $extraHeaders
            TimeoutSec = 15
        }
        if ($body) { $params.Body = $body }

        $response = Invoke-RestMethod @params
        Write-Host "  [PASS] $label" -ForegroundColor Green
        $script:PASS++
        return $response
    } catch {
        Write-Host "  [FAIL] $label : $($_.Exception.Message)" -ForegroundColor Red
        if ($_.Exception.Response) {
            $reader = New-Object System.IO.StreamReader($_.Exception.Response.GetResponseStream())
            Write-Host "     Response: $($reader.ReadToEnd())" -ForegroundColor Gray
        }
        $script:FAIL++
        return $null
    }
}

# ==============================================================
#  TEST 1: GET /api/documents  (FR-07)
# ==============================================================
Write-Host ""
Write-Host "------------------------------------------------" -ForegroundColor DarkGray
Write-Host "  TEST 1: GET /api/documents (list blobs)" -ForegroundColor White

$r = Test-Endpoint "GET /documents -> 200" "GET" "$BASE_URL/documents"
if ($r) {
    Write-Host "    Documents found: $($r.document_count)" -ForegroundColor Gray
    Write-Host "    Key Vault status: $($r.key_vault_status)" -ForegroundColor Gray
}

# ==============================================================
#  TEST 2: GET /api/documents/sample.txt  (FR-08)
# ==============================================================
Write-Host ""
Write-Host "------------------------------------------------" -ForegroundColor DarkGray
Write-Host "  TEST 2: GET /api/documents/sample.txt (SAS URL)" -ForegroundColor White

$r = Test-Endpoint "GET /documents/sample.txt -> 200" "GET" "$BASE_URL/documents/sample.txt"
if ($r -and $r.sas_url) {
    Write-Host "    [OK] SAS URL generated (expires: $($r.expires_at))" -ForegroundColor Green
    Write-Host "    Verifying SAS URL downloads the blob..." -ForegroundColor Gray
    try {
        $sasResp = Invoke-RestMethod -Uri $r.sas_url -Method GET
        Write-Host "    [OK] SAS URL works - blob content received" -ForegroundColor Green
    } catch {
        Write-Host "    [WARN] SAS URL test skipped/failed: $_" -ForegroundColor Yellow
    }
}

# ==============================================================
#  TEST 3: POST /api/documents  (FR-09)
# ==============================================================
Write-Host ""
Write-Host "------------------------------------------------" -ForegroundColor DarkGray
Write-Host "  TEST 3: POST /api/documents?filename=test-upload.txt" -ForegroundColor White

$uploadBody = [System.Text.Encoding]::UTF8.GetBytes("SecureVault upload test $(Get-Date -Format 'u')")
$r = Test-Endpoint "POST /documents -> 201" "POST" `
    "$BASE_URL/documents?filename=test-upload.txt" `
    @{"Content-Type"="text/plain"} `
    $uploadBody

if ($r) {
    Write-Host "    Uploaded: $($r.filename) ($($r.size_bytes) bytes)" -ForegroundColor Gray
}

# ==============================================================
#  Summary
# ==============================================================
Write-Host ""
Write-Host "------------------------------------------------" -ForegroundColor DarkGray
$total = $PASS + $FAIL
Write-Host "  Results: $PASS/$total tests passed" -ForegroundColor White

if ($FAIL -eq 0) {
    Write-Host ""
    Write-Host "=================================================" -ForegroundColor Cyan
    Write-Host "  All endpoint tests passed!" -ForegroundColor Green
    Write-Host "  Next: powershell -ExecutionPolicy Bypass -File scripts\Run-Phase5.ps1" -ForegroundColor Cyan
    Write-Host "=================================================" -ForegroundColor Cyan
} else {
    Write-Host ""
    Write-Host "  [WARN] $FAIL test(s) failed." -ForegroundColor Yellow
}
