# SecureVault — Architecture

## System Overview

SecureVault wires five Azure services together through Entra ID identity, with zero hardcoded credentials anywhere in the codebase.

## Component Diagram

```mermaid
flowchart TB
    subgraph Caller["External Caller (curl / Postman / App)"]
        C[Service Principal\nor Human User]
    end

    subgraph EntraID["Microsoft Entra ID"]
        APP[App Registration]
        CA[Conditional Access\nPolicy Engine]
        JWKS[JWKS Public Keys\nEndpoint]
    end

    subgraph Azure["Azure Cloud"]
        subgraph FunctionApp["Azure Function App"]
            direction TB
            AUTH[auth.py\nJWT Validation]
            EP1["GET /documents\nList blobs"]
            EP2["GET /documents/{file}\nSAS URL"]
            EP3["POST /documents\nUpload file"]
            MI[System-assigned\nManaged Identity]
        end

        subgraph Storage["Azure Blob Storage"]
            CONT[documents container]
        end

        subgraph KV["Azure Key Vault"]
            SEC[app-signing-key\nSecret]
        end
    end

    %% Path A: Caller → Function App
    C -->|"1. Request token\n(client credentials)"| APP
    APP -->|"2. Issue JWT\n(RS256 signed)"| C
    C -->|"3. Bearer token\nHTTP request"| AUTH

    %% Token validation
    AUTH -->|"4. Fetch JWKS\n(public endpoint)"| JWKS
    AUTH -->|"5. ✅ Valid → execute\n❌ Invalid → 401"| EP1

    %% Path B: Function → Azure (Managed Identity)
    MI -->|"IMDS token\n(automatic)"| EP1
    MI -->|"IMDS token\n(automatic)"| EP2
    MI -->|"IMDS token\n(automatic)"| EP3

    EP1 -->|"Storage Blob Data Reader\nRBAC role"| CONT
    EP2 -->|"User Delegation Key\n(SAS generation)"| CONT
    EP3 -->|"Storage Blob Data Contributor\nRBAC role"| CONT
    EP1 -->|"Key Vault Secrets User\nRBAC role"| SEC

    %% Conditional Access
    C -->|"Portal login"| CA
    CA -->|"MFA required"| C
```

## Authentication Flows

### Path A — API Caller → Function App

```
Caller → POST /oauth2/v2.0/token → Entra ID
Entra ID → JWT (RS256, max 1hr lifetime)
Caller → GET /api/documents  Authorization: Bearer <jwt>
Function auth.py → GET /discovery/v2.0/keys (JWKS)
Function validates: signature ✓  issuer ✓  audience ✓  expiry ✓
→ 200 OK (or 401 if any check fails)
```

### Path B — Function App → Azure Resources (Managed Identity)

```
Function code calls DefaultAzureCredential()
Azure IMDS (169.254.169.254) issues short-lived token silently
Token used for Blob Storage (Reader / Contributor) and Key Vault (Secrets User)
Zero secrets. Zero credentials. Zero rotation burden.
```

## RBAC Assignments (Least-Privilege)

| Identity | Role | Scope |
|---|---|---|
| Managed Identity | Storage Blob Data Reader | `/containers/documents` (not account) |
| Managed Identity | Storage Blob Data Contributor | `/containers/documents` (not account) |
| Managed Identity | Key Vault Secrets User | `/vaults/securevault-kv` (not subscription) |

All scoped to the **resource level** — never subscription or management group.

## IAM Primitives Coverage

| Primitive | Where Used |
|---|---|
| Entra ID (tenant authority) | Token issuance + JWKS |
| App Registration | API definition + audience |
| Service Principal | Local dev auth (client credentials) |
| System-assigned Managed Identity | Function → Storage + Key Vault |
| Azure RBAC | 3 role assignments at resource scope |
| Key Vault | Secret storage + RBAC-gated access |
| Conditional Access | MFA enforcement for portal access |
| OAuth 2.0 Client Credentials | Local token acquisition |
| JWT (RS256) | API bearer token |
| User Delegation SAS | Blob download URLs (no storage key) |
