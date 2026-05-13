# SecureVault 🔐

**Azure IAM Secure Document Retrieval System**

A hands-on portfolio project demonstrating enterprise-grade Identity & Access Management patterns on Microsoft Azure — built to mirror real-world patterns used in aerospace, defense, and government cloud deployments.

[![Python](https://img.shields.io/badge/Python-3.11-blue?logo=python)](https://python.org)
[![Azure Functions](https://img.shields.io/badge/Azure%20Functions-v4-blue?logo=microsoftazure)](https://azure.microsoft.com/en-us/products/functions)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow.svg)](LICENSE)
[![No Hardcoded Secrets](https://img.shields.io/badge/Secrets-Zero%20Hardcoded-green)](docs/architecture.md)

---

## What Is SecureVault?

SecureVault is a minimal, cloud-native REST API that allows authenticated users to manage documents stored in Azure Blob Storage. Its purpose is not the documents — it's the **identity model underneath**:

| Azure IAM Primitive | How SecureVault Uses It |
|---|---|
| **Entra ID** (formerly Azure AD) | Issues and validates all OAuth 2.0 JWT tokens |
| **App Registration** | Defines the API's identity in Entra ID |
| **Service Principal** | Local development authentication (client credentials) |
| **System-assigned Managed Identity** | Function App → Blob Storage + Key Vault (zero secrets) |
| **Azure RBAC** | Least-privilege roles scoped to resource level |
| **Azure Key Vault** | Runtime secrets store — no env vars containing secrets |
| **Conditional Access** | MFA enforcement for Azure portal access |

---

## Architecture

```
┌──────────────────────────────────────────────────────────────┐
│  External Caller (curl / Postman)                           │
│  - Authenticates to Entra ID via Client Credentials         │
│  - Receives JWT and attaches as Bearer token                │
└────────────────────────┬─────────────────────────────────────┘
                         │ Authorization: Bearer <JWT>
                         ▼
┌──────────────────────────────────────────────────────────────┐
│  Azure Function App (Python 3.11)                           │
│  ┌─────────────────────────────────┐                        │
│  │  auth.py — JWT Validation       │                        │
│  │  Fetches JWKS from Entra ID     │                        │
│  │  Validates: sig / iss / aud / exp│                       │
│  └───────────┬─────────────────────┘                        │
│              │ ✅ Valid → execute   ❌ Invalid → 401         │
│  ┌───────────▼─────────────────────┐                        │
│  │  Endpoints                      │  System-assigned        │
│  │  GET  /api/documents            │◄─ Managed Identity ───┐ │
│  │  GET  /api/documents/{filename} │                       │ │
│  │  POST /api/documents            │                       │ │
│  └─────────────────────────────────┘                       │ │
└──────────────────────────────────────────────────────────────┘
         │ Storage Blob Data Reader/Contributor                │
         ▼                                                     │
┌──────────────────┐      ┌──────────────────────────────────┐ │
│  Azure Blob      │      │  Azure Key Vault                 │ │
│  Storage         │      │  - app-signing-key secret        │ │
│  (container:     │      │  - Soft-delete + purge protection│ │
│   documents)     │      │  - Key Vault Secrets User RBAC   │ │
└──────────────────┘      └──────────────────────────────────┘ │
         ▲                           ▲                          │
         └───────────────────────────┴──────────────────────────┘
                    Managed Identity (no secrets ever)
```

> See the interactive [Mermaid diagram](docs/architecture.md) for the full auth flow.

---

## API Endpoints

All endpoints require `Authorization: Bearer <entra-id-token>`. Unauthenticated requests return **HTTP 401**.

| Method | Endpoint | Description | FR |
|---|---|---|---|
| `GET` | `/api/documents` | List all blobs in the container | FR-07 |
| `GET` | `/api/documents/{filename}` | Get a 30-minute SAS download URL | FR-08 |
| `POST` | `/api/documents?filename=<name>` | Upload a document | FR-09 |

### Example: List Documents

```bash
# Step 1: Get a token
TOKEN=$(curl -s -X POST \
  "https://login.microsoftonline.com/$AZURE_TENANT_ID/oauth2/v2.0/token" \
  -d "grant_type=client_credentials" \
  -d "client_id=$AZURE_CLIENT_ID" \
  -d "client_secret=$AZURE_CLIENT_SECRET" \
  -d "scope=api://$FUNCTION_APP_CLIENT_ID/.default" \
  | python3 -c "import sys,json; print(json.load(sys.stdin)['access_token'])")

# Step 2: Call the API
curl -H "Authorization: Bearer $TOKEN" \
  https://<function-app-name>.azurewebsites.net/api/documents
```

**Response:**
```json
{
  "caller": "your-service-principal-object-id",
  "container": "documents",
  "document_count": 1,
  "documents": [
    {
      "name": "sample.txt",
      "size_bytes": 50,
      "last_modified": "2026-05-13T20:00:00+00:00",
      "content_type": null
    }
  ],
  "key_vault_status": "ok"
}
```

### Example: Unauthenticated Request → 401

```bash
curl https://<function-app-name>.azurewebsites.net/api/documents
# → HTTP 401
# { "error": "Authorization header is required" }
```

---

## Setup Guide

### Prerequisites

- [ ] Azure CLI installed: `az --version`
- [ ] Python 3.11 installed: `python3 --version`
- [ ] Azure Functions Core Tools: `npm i -g azure-functions-core-tools@4`
- [ ] An Azure subscription (Free Tier works)
- [ ] `jq` and `curl` installed (for test scripts)

---

### Phase 1 & 2 — Provision Azure Resources

```bash
# Login to Azure
az login

# Run the provisioning script
chmod +x scripts/01_provision.sh
./scripts/01_provision.sh
```

This script will:
- Register the app in **Entra ID** (App Registration + Service Principal)
- Create a **Resource Group** (`securevault-rg`)
- Create a **Storage Account** with a `documents` container (public access OFF)
- Create a **Key Vault** (soft-delete + purge protection ON)
- Store a test secret `app-signing-key` in Key Vault
- Write all IDs/URLs to `.env` (gitignored — safe)

---

### Phase 3 — Deploy Function App

```bash
chmod +x scripts/02_deploy_function.sh
./scripts/02_deploy_function.sh
```

This script will:
- Create the Function App (Consumption plan, Python 3.11)
- **Enable system-assigned Managed Identity** → visible in Entra ID → Enterprise Applications
- Set all app settings (no secrets — just IDs/URLs)
- Deploy the Python code

---

### Phase 4 — Assign RBAC Roles

```bash
chmod +x scripts/03_assign_rbac.sh
./scripts/03_assign_rbac.sh
```

**Roles assigned (all scoped to resource, not subscription):**

| Role | Identity | Scope |
|---|---|---|
| Storage Blob Data Reader | Managed Identity | `/containers/documents` |
| Storage Blob Data Contributor | Managed Identity | `/containers/documents` |
| Key Vault Secrets User | Managed Identity | `/vaults/securevault-kv` |

---

### Phase 5 — Test Endpoints

```bash
chmod +x scripts/04_test_endpoints.sh
./scripts/04_test_endpoints.sh
```

Expected output:
```
✅  PASS — GET /api/documents returned 200
✅  PASS — GET /api/documents/sample.txt returned SAS URL
✅  PASS — POST /api/documents returned 201 Created
```

---

### Phase 6 — Conditional Access (Portal — Manual)

> Conditional Access requires Entra ID P1 or P2 (or Microsoft 365 E3+).  
> If you have a free tier tenant, this step is documented for demonstration.

1. Go to **Entra ID → Security → Conditional Access → Policies**
2. Click **New policy** → Name: `SecureVault — Require MFA for Portal`
3. **Users**: Select your admin account
4. **Target resources**: Microsoft Azure Management (or All cloud apps)
5. **Grant**: Require Multi-factor Authentication ✅
6. **Enable policy**: On
7. Test by opening a new private browser window and navigating to `portal.azure.com` → MFA should be triggered

📸 *[Add portal screenshot showing MFA required here]*

---

### Phase 7 — Negative & Security Tests

```bash
chmod +x scripts/05_negative_test.sh
./scripts/05_negative_test.sh
```

Expected output:
```
✅  PASS — No token → 401
✅  PASS — Malformed token → 401
✅  PASS — Tampered JWT → 401
✅  PASS — Empty bearer → 401
```

---

## Security Design

### Zero Hardcoded Credentials

The codebase uses `DefaultAzureCredential` from `azure-identity`:

```python
# In production (Azure): automatically uses Managed Identity
# Locally: reads AZURE_TENANT_ID / CLIENT_ID / CLIENT_SECRET from .env
credential = DefaultAzureCredential()

# Blob Storage — no connection string
blob_client = BlobServiceClient(account_url, credential=credential)

# Key Vault — no secret in env
kv_client = SecretClient(vault_url, credential=credential)
value = kv_client.get_secret("app-signing-key").value
```

### What's Gitignored

```
.env                 ← all real credentials (generated by 01_provision.sh)
local.settings.json  ← Azure Functions local secrets
.azure/              ← Azure CLI session data
__pycache__/         ← Python bytecode
.python_packages/    ← local pip install for deployment
```

---

## Verification Checklist (PRD Success Criteria)

| Criteria | How to Verify |
|---|---|
| ✅ `curl` with valid token → 200 | `04_test_endpoints.sh` |
| ✅ `curl` without token → 401 | `05_negative_test.sh` |
| ✅ Managed Identity has 2 RBAC assignments | `az role assignment list --assignee <principalId>` |
| ✅ Python code has zero connection strings/secrets | `grep -r "connection_string\|password\|secret =" function_app/` |
| ✅ Key Vault shows Managed Identity with Secrets User | Azure Portal → Key Vault → Access Control |
| ✅ Entra ID sign-in logs show SP auth event | Portal → Entra ID → Sign-in logs |
| ✅ Key Vault diagnostic logs show secret read | Portal → Key Vault → Diagnostic settings → Logs |
| ✅ Conditional Access policy enforces MFA | Portal → Entra ID → Conditional Access |
| ✅ GitHub repo has no secrets in git history | `git log -p \| grep -i "secret\|password\|key ="` |

---

## Project Structure

```
securevault/
├── function_app/
│   ├── function_app.py      # 3 API endpoints (list, SAS, upload)
│   ├── auth.py              # JWT validation via Entra ID JWKS
│   ├── requirements.txt     # azure-identity, azure-storage-blob, etc.
│   └── host.json            # Azure Functions v2 config
├── scripts/
│   ├── 01_provision.sh      # Phase 1+2: Entra ID + resources
│   ├── 02_deploy_function.sh # Phase 3: deploy + Managed Identity
│   ├── 03_assign_rbac.sh    # Phase 4: RBAC role assignments
│   ├── 04_test_endpoints.sh # Phase 5: happy-path tests
│   └── 05_negative_test.sh  # Phase 7: security / 401 tests
├── docs/
│   └── architecture.md      # Mermaid diagram + IAM reference
├── .env.example             # Template — copy to .env, never commit
├── .gitignore               # Blocks all secrets from git
└── README.md
```

---

## Tech Stack

| Layer | Technology |
|---|---|
| Runtime | Python 3.11 (Azure Functions v4) |
| Azure SDK | `azure-identity`, `azure-storage-blob`, `azure-keyvault-secrets` |
| JWT Validation | `PyJWT` + Entra ID JWKS |
| Local Auth | `MSAL` via client credentials (Service Principal) |
| Deployment | Azure CLI + Functions Core Tools |
| Infrastructure | Manual `az` CLI (scripts documented for reproducibility) |

---

## IAM Concepts Reference

| Primitive | Plain Language | Real-World Analogue |
|---|---|---|
| **Entra ID** | Central trust authority for all identities | Okta / Ping Identity at Exostar |
| **App Registration** | API definition in Entra ID | OAuth 2.0 resource server config |
| **Service Principal** | App's runtime identity in your tenant | Exostar workload credentials |
| **Managed Identity** | Azure-managed SP with zero visible credentials | Gold standard for service-to-service auth |
| **RBAC** | Who can do what on which resource | Least-privilege IAM at defense contractors |
| **Key Vault** | Tamper-resistant secret store | Federation metadata / signing key management |
| **Conditional Access** | Policy engine for sign-in decisions | MFA enforcement for defense contractor portals |

---

## Author

**Aneesh Mussim (Sai)**  
Built for the Exostar IAM / Data Integration Fellow role — demonstrating enterprise Azure IAM patterns in a single coherent project.

---

## License

MIT — free to use as a portfolio artifact.
