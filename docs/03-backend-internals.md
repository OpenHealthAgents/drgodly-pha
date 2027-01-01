# 03 · Backend Internals (`server/app/`)

Deep engineering reference for the FastAPI BFF internals, persistence schema, upstream clients, FHIR Saga transaction pattern, agent layer, and safety guardrails.

---

## 1. Application Lifecycle (`app/main.py`)

- **`lifespan`**: Calls `await init_db()` on startup, running `Base.metadata.create_all` against the configured async SQLAlchemy engine.
- **Middleware**: `CORSMiddleware` configured from `settings.cors_origins`, `allow_credentials=True`, `allow_methods=["*"]`, `allow_headers=["*"]`.
- **Router Mounting**: `app.include_router(v1_router)` aggregates 8 sub-routers (`auth`, `records`, `chat`, `care`, `devices`, `manager`, `video`, `clinical`) under `/v1` via [`app/routers/__init__.py`](../server/app/routers/__init__.py).
- **Concurrent Health Probe**: `GET /health` executes `iam_client.health()`, `fhir_client.health()`, `filenest_client.health()`, and `hms_client.health()` concurrently via `asyncio.gather()`.

---

## 2. Configuration (`app/config.py`)

Managed by Pydantic `BaseSettings` (`SettingsConfigDict(env_file=".env", env_file_encoding="utf-8", extra="ignore")`):

| Env Var / Field | Type | Default | Purpose |
| --- | --- | --- | --- |
| `ENVIRONMENT` (`environment`) | `str` | `"development"` | Runtime environment tag |
| `PORT` (`port`) | `int` | `8080` | HTTP bind port |
| `CORS_ORIGINS` (`cors_origins`) | `list[str]` | `["*"]` | Allowed CORS origins (JSON list in `.env`) |
| `DATABASE_URL` (`database_url`) | `str` | `"sqlite+aiosqlite:///./drgodly_local.db"` | Async SQLAlchemy DSN (`postgresql+asyncpg://...` in Docker) |
| `IAM_URL` (`iam_url`) | `str` | `"http://localhost:5001"` | `refer/bezs-iam` base URL |
| `FHIR_SERVER_URL` (`fhir_server_url`) | `str` | `"http://localhost:8000"` | `refer/fhir-server` base URL |
| `FHIR_MCP_URL` (`fhir_mcp_url`) | `str` | `"http://localhost:8002"` | `refer/fhir/fhir-mcp` base URL |
| `FILENEST_URL` (`filenest_url`) | `str` | `"http://localhost:8003"` | `refer/bezs-filenest` base URL |
| `FILENEST_PROJECT_ID` (`filenest_project_id`) | `str` | `"drgodly-default"` | Target FileNest project identifier |
| `HMS_URL` (`hms_url`) | `str` | `"http://localhost:4000"` | `refer/bezs-hms` clinician portal URL |
| `SERVICE_BEARER_TOKEN` (`service_bearer_token`) | `str` | `""` | Optional fallback bearer token when user token is absent |
| `HTTP_TIMEOUT_SECONDS` (`http_timeout_seconds`) | `float` | `10.0` | Read/write timeout for upstream HTTP calls |
| `UPSTREAM_CONNECT_TIMEOUT_SECONDS` (`upstream_connect_timeout_seconds`) | `float` | `0.5` | Fast-fail TCP connect timeout for upstream clients |

---

## 3. Database Schema (`app/db.py`)

Uses SQLAlchemy 2.0 declarative mapped classes (`Base`) with `create_async_engine(settings.database_url, echo=False)` and `async_sessionmaker(..., expire_on_commit=False)`.

```mermaid
erDiagram
    HABITS {
        varchar(64) id PK
        varchar(255) title
        varchar(32) time_label
        varchar(64) category
        boolean completed
        timestamptz created_at
    }
    MEALS {
        varchar(64) id PK
        varchar(255) name
        integer kcal
        integer protein_grams
        varchar(32) time_label
        timestamptz created_at
    }
    HYDRATION_LOGS {
        integer id PK
        integer delta_ml
        timestamptz created_at
    }
    VAULT_RECORDS {
        varchar(64) id PK
        varchar(64) draft_id "indexed"
        varchar(255) title
        varchar(64) category
        varchar(32) report_date
        varchar(255) facility_name
        varchar(128) source_label
        varchar(255) file_name "nullable"
        varchar(64) fhir_mode
        json payload
        timestamptz created_at
    }
    DEVICE_PUSH_TOKENS {
        integer id PK
        varchar(64) patient_id "indexed"
        varchar(32) platform
        text token
    }
    FAMILY_LINKS {
        varchar(64) id PK
        varchar(64) guardian_user_id "indexed"
        varchar(64) child_patient_id
        varchar(128) child_name
        varchar(64) relationship
    }
```

### Design Notes
- **Dual-DB Compatibility:** All column types (`String`, `Integer`, `Boolean`, `JSON`, `Text`, `DateTime(timezone=True)`) work identically on both **SQLite (`aiosqlite`)** and **PostgreSQL 16 (`asyncpg`)**.
- **In-memory Ephemeral Stores:**
  - `records._DRAFTS`: Process-local dict holding OCR drafts pending user review.
  - `records._VAULT_RECORDS`: Process-local fallback list (primary source is `VaultRecordRow` when rows exist).
  - `video._SESSIONS`: Process-local dict holding initialized Video AI session descriptors.
- **Schema Migrations:** Currently uses `Base.metadata.create_all` in `init_db()` (no Alembic migrations configured yet for the BFF DB; `refer/fhir-server` runs its own `alembic upgrade head`).

---

## 4. Upstream HTTP Clients (`app/clients/` & `app/agents/mcp_client.py`)

Every client constructs `httpx.Timeout(read_timeout, connect=settings.upstream_connect_timeout_seconds)` to prevent slow connection-refused stalls during offline local development.

| Client Singleton | File | Key Endpoints Called | Special Behavior |
| --- | --- | --- | --- |
| `fhir_client` (`FhirClient`) | `app/clients/fhir_client.py` | `{FHIR}/health`, `/api/fhir/v1/*`, `/api/v1/terminology/search`, `/api/v1/validate/` | Sends `Accept` + `Content-Type: application/fhir+json`. Implements idempotent `create_resource()` and compensating `commit_record_saga()`. |
| `iam_client` (`IamClient`) | `app/clients/iam_client.py` | `{IAM}/api/auth/ok`, `/api/auth/sign-in/email`, `/api/auth/sign-up/email`, `/api/auth/get-session` | Returns `None` on errors or non-200/201 responses so BFF auth falls back to `local-dev`. |
| `filenest_client` (`FileNestClient`) | `app/clients/filenest_client.py` | `{FN}/health`, `/v1/projects/{project_id}/files/upload`, presigned `PUT`, `/files/{file_id}/confirm` | 3-step presigned upload flow returning `{ file_id, url, storage: "filenest" }`. |
| `hms_client` (`HmsClient`) | `app/clients/hms_client.py` | `{HMS}/` | Health probe only; `care.py` attaches `hmsPortalUrl` to doctor & consult responses. |
| `dual_mcp_client` (`DualMcpClient`) | `app/agents/mcp_client.py` | `{MCP}/mcp` (JSON-RPC 2.0 `tools/call`) | Forwards user bearer JWT and supports `Accept: application/json` (compact) or `application/fhir+json`. |

### 4.1 FHIR Record Saga (`FhirClient.commit_record_saga`)

Because `refer/fhir-server` does not expose atomic FHIR transaction `Bundle` writes (Gap G1 in `drgodly-backend-analysis/05-fhir-server-gaps.md`), `fhir_client` executes a **compensating saga**:

1. **Idempotent Create:** For each `(resource_type_path, payload)` tuple:
   - If `payload["identifier"]` is non-empty, executes `GET /{type}?identifier={system}|{value}` first.
   - If an existing resource is found, returns it directly (preventing duplicate writes on retry).
   - Otherwise executes `POST /{type}` and appends `(path, created)` to `created`.
2. **Provenance Linkage:** If `provenance_template` is provided and at least one resource succeeded, collects `target: [{ reference: "{resourceType}/{id}" }]` and creates a `Provenance` resource at `POST /provenances`.
3. **Compensating Rollback:** On any exception, iterates `reversed(created)` and issues best-effort `DELETE /{path}/{id}` for each created resource, then re-raises the original exception so the router falls back cleanly to `fhirMode: "local-fallback"`.

---

## 5. FHIR-Native Agent Layer (`app/agents/fhir_agents.py`)

| Agent Singleton | `agent_id` | Scope | Primary Responsibility |
| --- | --- | --- | --- |
| `context_agent` (`FhirContextQueryAgent`) | `fhir_context_agent` | **Read-only** | Tries `dual_mcp_client.call_fhir_mcp("search_observations", ...)` with compact `application/json`; falls back to concurrent REST reads (`observations`, `medication-statements`, `conditions`, `allergy-intolerances`). |
| `ingestion_agent` (`FhirIngestionAgent`) | `fhir_ingestion_agent` | **Write-scoped** | Builds HITL A2UI confirmation cards (`build_hitl_a2ui_card()`) — never commits unverified extractions silently. Writes verified resources via `commit_record_saga()`. |
| `wearable_rollup_agent` (`WearableRollupAgent`) | `wearable_rollup_agent` | **Write-scoped** | Kestra-triggered writer emitting LOINC `8867-4` (7-day Resting HR Mean, `/min`) and `59408-5` (Nocturnal SpO2 Nadir, `%`) concurrently. Queues locally on FHIR failure. |
| `careplan_export_agent` (`FhirCarePlanExportAgent`) | `fhir_careplan_agent` | **Write-scoped** (+ export) | Concurrently fetches `observations`, `medication-statements`, and `conditions`, assembling a FHIR R4 `Bundle` (`type: "document"`). |

---

## 6. Guardrails & Least-Privilege Enforcement (`app/agents/guardrails.py`)

### 6.1 Emergency Short-Circuit (`check_emergency`)
- Scans `text.lower()` for substrings in:
  `("chest pain", "suicide", "suicidal", "stroke", "can't breathe", "unconscious")`.
- Maps region (`region.upper()`) via `EMERGENCY_NUMBERS`: `US → 911`, `IN → 108`, `UK → 999`, `EU → 112`, `MENA → 998` (defaults to `911`).
- Returns immediately with `agent: "Safety Guard (NeMo Rail)"`, `safetyVerified: true`, `emergency: true`, `emergencyNumber`, and an A2UI directive `{ "type": "emergency", "number": number }`.

### 6.2 FHIR Write Rail (`assert_fhir_write_allowed`)
```python
WRITE_SCOPED_AGENTS = frozenset({
    "fhir_ingestion_agent",
    "wearable_rollup_agent",
    "fhir_careplan_agent",
})
```
- Raises `PermissionError` immediately if any non-listed agent (such as `fhir_context_agent`) attempts a write.
- **Production note:** Currently allows `bearer_token=None` for local dev fallback without live IAM. Before production deployment, enforce strict JWT presence & signature verification when `settings.environment == "production"`.

---

## 7. FHIR Translation Engine (`app/routers/records.py`)

`_build_fhir_resources(req: ConfirmDraftRequest)` translates a confirmed draft into ordered `(endpoint_path, fhir_dict)` tuples:

1. Always creates a `DocumentReference` at `document-references` with `status: "current"`, `docStatus: "final"`, category coding `https://drgodly.example/CodeSystem/record-category`, and draft identifier `https://drgodly.example/draft`.
2. For each item in `req.items`, dispatches by `documentType` / `codeSystem`:
   - `documentType == "prescriptions"` OR `codeSystem == "RxNorm"` → **`MedicationStatement`** (`medication-statements`, `status: "active"`)
   - `documentType == "vaccines"` OR `codeSystem == "CVX"` → **`Immunization`** (`immunizations`, `status: "completed"`, `primarySource: false`)
   - `codeSystem in ("ICD-10", "ICD-10-CM")` → **`Condition`** (`conditions`, `clinicalStatus: "active"`)
   - Default → **`Observation`** (`observations`, `status: "final"`, `category: "laboratory"`), extracting numeric values via `_extract_numeric()` into `valueQuantity` (`http://unitsofmeasure.org`) or falling back to `valueString`, plus `interpretation` (`High → H`, `Low → L`, `Normal → N`) and optional `referenceRange`.
