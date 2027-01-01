# 01 · System Architecture

## 1. Architectural Overview

DrGodly PHA uses a **Backend-for-Frontend (BFF)** architecture with **graceful offline degradation** across every layer. The Flutter client communicates exclusively with the FastAPI BFF (`server/`), which coordinates local BFF state (SQLAlchemy async DB), deterministic clinical safety rules, AI agent workflows, and optional upstream `refer/` microservices.

```mermaid
flowchart TB
    subgraph Client["Client Plane — Flutter App (app/)"]
        UI["UI Shell: Ask DrGodly · Manager · Video AI · Devices · Care"]
        RP["Riverpod State: Auth · RegionConfig · ElderMode · ShellNav · HealthRecords"]
        A2UI["A2UI v1.0 Surface Engine (a2ui_core + a2ui_flutter)"]
        API["DrGodlyApiClient (HTTP/JSON + Multipart, 8s/12s timeout)"]
        UI --> RP
        UI --> A2UI
        RP --> API
    end

    subgraph BFF["Orchestration & Safety Plane — FastAPI Server (server/ :8080)"]
        GW["FastAPI Routers (/v1/*) + CORS Middleware"]
        GR["Guardrails (NeMo-style Emergency & FHIR Write Rail)"]
        AG["4 FHIR Agents (Context · Ingestion · Wearable Rollup · CarePlan Export)"]
        DET["Deterministic Clinical Rules (Fever Triage · DDI · Growth · Vaccines)"]
        ORM["Async SQLAlchemy ORM (6 tables)"]
        GW --> GR
        GW --> AG
        GW --> DET
        GW --> ORM
    end

    subgraph Data["Local BFF Persistence"]
        DB[("PostgreSQL 16 (:5438) or SQLite (drgodly_local.db)")]
        ORM --> DB
    end

    subgraph Upstreams["Optional Upstream Plane (refer/ services)"]
        IAM["bezs-iam (:5001) — BetterAuth / OIDC / JWKS"]
        FHIR["fhir-server (:8000) — FHIR R4 + Terminology + Validator"]
        MCP["fhir-mcp (:8002) — Streamable-HTTP MCP Tools"]
        FN["bezs-filenest (:8003) — Object Storage & AV Scan"]
        HMS["bezs-hms (:4000) — Clinician / Telemedicine Portal"]
    end

    subgraph Ext["External Triggers (Placeholders)"]
        KESTRA["kestra/ — Scheduled Wearable Rollups"]
        AGENT["agent/ — External Agent Orchestrator"]
    end

    API -->|"REST / HTTPS"| GW
    GW --> IAM
    AG --> MCP
    AG --> FHIR
    GW --> FN
    GW --> HMS
    KESTRA -->|"POST /v1/devices/rollup"| GW
    AGENT -.->|"Future orchestration"| GW
```

---

## 2. Three-Plane Separation Principle

The platform separates responsibilities into three distinct planes (mirrored in the Profile modal's privacy statement and backend module boundaries):

| Plane | Components | Data Sensitivity & Rules |
| --- | --- | --- |
| **1. Identity & Access Plane** | `bezs-iam` (`:5001`), `server/app/routers/auth.py`, `app/lib/features/auth/` | Issues session/JWT tokens. Guest mode (`is_guest: true`, `patient_id: null`) is explicitly isolated with **no server-side FHIR clinical data**. |
| **2. Clinical System of Record Plane** | `fhir-server` (`:8000`), `fhir_client.py`, `fhir_agents.py`, `guardrails.py` | Stores FHIR R4 resources (`Patient`, `DocumentReference`, `Observation`, `MedicationStatement`, `Immunization`, `Condition`, `Provenance`, `Appointment`). Writes pass through the **FHIR Write Rail** (`WRITE_SCOPED_AGENTS`). |
| **3. BFF App State & Orchestration Plane** | `server/app/db.py` (Postgres/SQLite), `manager.py`, `clinical.py`, `video.py` | Persists non-FHIR engagement state (habits, meals, hydration logs, push tokens, family guardian links, local vault fallback cache). Never stores raw PHI in telemetry logs. |

---

## 3. Runtime & Deployment Modes

DrGodly supports **four progressive runtime topologies** with zero client code changes (only `--dart-define=DRGODLY_API_URL=...` and backend env vars):

| Mode | Active Components | Persistence | Behavior |
| --- | --- | --- | --- |
| **1. Standalone Client Preview** | `app/` only (no server) | In-memory Dart state + seeded static data | Every `DrGodlyApiClient` call catches network errors and returns `null`. Auth, chat, records, manager, devices, care, and video flows all stay interactive locally. |
| **2. Local BFF Development** *(verified in E2E)* | `app/` + `server/` (`:8080`) | SQLite (`drgodly_local.db`) | Full BFF REST contract works. Fast-fail `0.5s` connect timeouts prevent upstream hangs; `/health` runs concurrently (~0.7s). Vault records, habits, meals, hydration, family links, and push tokens persist in SQLite. |
| **3. Core Docker Compose Stack** | `drgodly-server`, `drgodly-db` (PG 16), `fhir-server`, `fhir-db` (PG 15), `fhir-redis` | PostgreSQL + Redis | Real FHIR R4 persistence, Terminology search, Resource validation, and Saga commits with `Provenance`. |
| **4. Full Platform (`--profile mcp` + `--profile full`)** | Mode 3 + `fhir-mcp`, `bezs-iam`, `filenest-backend`, `bezs-hms` | PostgreSQL + Redis + FileNest object storage | Live BetterAuth sign-in/JWKS, presigned FileNest uploads, Streamable-HTTP MCP tool calls from `FhirContextQueryAgent`, and HMS clinician portal links. |

---

## 4. Core End-to-End Sequence Flows

### 4.1 Authentication & Patient Linking

```mermaid
sequenceDiagram
    actor User
    participant App as Flutter AuthNotifier
    participant BFF as FastAPI /v1/auth/sign-in
    participant IAM as bezs-iam (:5001)
    participant FHIR as fhir-server (:8000)

    User->>App: Submit email + password
    App->>App: Validate email format & password >= 6 chars
    App->>BFF: POST /v1/auth/sign-in (8s timeout)
    BFF->>IAM: POST /api/auth/sign-in/email (0.5s connect timeout)
    alt IAM online (200 OK)
        IAM-->>BFF: { token, user: { id, name } }
        Note over BFF: iam_source = "bezs-iam"
    else IAM offline / non-200
        Note over BFF: iam_source = "local-dev", generated usr_<ts>
    end
    BFF->>FHIR: GET /api/fhir/v1/patients/me (or POST ?link_me=true)
    alt FHIR online
        FHIR-->>BFF: { id: "<patient_id>" }
    else FHIR offline
        Note over BFF: patient_id = null
    end
    BFF-->>App: AuthUserResponse (200 OK)
    App->>App: Store accessToken & patientId on DrGodlyApiClient
    App-->>User: Navigate to DrGodlyShell (or Onboarding on Sign Up)
```

> **Guest mode shortcut:** Tapping *Continue as Guest* in Flutter invokes `continueAsGuest()` locally (no HTTP call, `isGuest: true`, `patientId: null`). The backend also provides `POST /v1/auth/guest` returning the matching guest contract.

### 4.2 Ask DrGodly Conversational Flow & Emergency Short-Circuit

```mermaid
sequenceDiagram
    actor User
    participant UI as AskDrGodlyScreen
    participant BFF as POST /v1/chat/sessions/{id}/messages
    participant GR as guardrails.check_emergency()
    participant CA as FhirContextQueryAgent
    participant MCP as fhir-mcp (:8002)
    participant FHIR as fhir-server (:8000)

    User->>UI: Send message (text or voice transcript)
    UI->>BFF: { message, region, patient_id }
    BFF->>GR: Scan lowercased text against EMERGENCY_KEYWORDS
    alt Emergency keyword matched
        GR-->>BFF: { emergency: true, emergencyNumber, a2ui: { type: "emergency" } }
        BFF-->>UI: Immediate 200 OK (bypasses LLM & FHIR!)
        UI-->>User: Render A2UI Emergency Escalation card (Call 911/108/999/112)
    else Non-emergency query
        BFF->>CA: get_clinical_snapshot(patient_id, token)
        alt patient_id is null
            CA-->>BFF: { source: "none", empty lists }
        else patient_id present
            CA->>MCP: tools/call search_observations
            alt MCP responds
                MCP-->>CA: { source: "fhir-mcp", observations }
            else MCP offline
                CA->>FHIR: asyncio.gather(observations, meds, conditions, allergies)
                FHIR-->>CA: { source: "fhir-server" | "offline-cache" }
            end
        end
        BFF-->>UI: { safetyVerified: true, emergency: false, reply, contextSource }
    end
```

### 4.3 Health Record Upload → HITL Review → FHIR R4 Saga

```mermaid
sequenceDiagram
    actor User
    participant UI as HealthRecordsVaultView / Sheets
    participant BFF as FastAPI /v1/records/*
    participant FN as bezs-filenest (:8003)
    participant ING as FhirIngestionAgent
    participant FHIR as fhir-server (:8000)
    participant DB as SQLAlchemy (vault_records)

    User->>UI: Choose source (PDF / Scan / Gallery / Regional Sync)
    UI->>BFF: POST /v1/records/uploads (multipart/form-data)
    BFF->>FN: init upload -> PUT bytes -> confirm
    Note over BFF: Stores draft in _DRAFTS[draft_id] with extracted items
    BFF-->>UI: Draft payload (status: pendingReview)
    UI-->>User: Open FhirReviewSheet (HITL edit/verify biomarkers)
    User->>UI: Confirm & Save to FHIR Record
    UI->>BFF: POST /v1/records/drafts/{draftId}/confirm
    BFF->>BFF: _build_fhir_resources() -> DocumentReference + Observations/Meds/Immunizations/Conditions
    BFF->>ING: commit_verified_resources(resources, provenance, token)
    ING->>ING: assert_fhir_write_allowed("fhir_ingestion_agent", token)
    ING->>FHIR: commit_record_saga() (idempotent GET by identifier -> POST -> Provenance)
    alt FHIR write error
        ING->>FHIR: Compensating DELETE in reverse order
        Note over BFF: Falls back to fhirMode = "local-fallback"
    else FHIR write succeeds
        Note over BFF: fhirMode = "fhir-server"
    end
    BFF->>DB: INSERT into vault_records
    BFF-->>UI: Saved record JSON
```

### 4.4 Kestra Wearable-to-FHIR Clinical Rollup

```mermaid
sequenceDiagram
    participant K as Kestra Pipeline (scheduled)
    participant BFF as POST /v1/devices/rollup
    participant WR as WearableRollupAgent
    participant FHIR as fhir-server (:8000)

    K->>BFF: { patient_id, resting_hr_mean, spo2_nadir }
    BFF->>WR: write_nightly_rollup(...)
    WR->>WR: assert_fhir_write_allowed("wearable_rollup_agent", token)
    par Concurrent Observation Writes (asyncio.gather)
        WR->>FHIR: POST /observations (LOINC 8867-4 Resting HR Mean)
        WR->>FHIR: POST /observations (LOINC 59408-5 Nocturnal SpO2 Nadir)
    end
    FHIR-->>WR: Created Observation (or queued-local fallback)
    WR-->>BFF: { agent, createdCount, observations }
    BFF-->>K: 200 OK
```

### 4.5 Video AI Session Flow

```mermaid
sequenceDiagram
    actor User
    participant UI as VideoAiScreen
    participant BFF as FastAPI /v1/video/*
    participant Vault as FhirReviewSheet (Lab mode)

    User->>UI: Tap Live / center Video AI FAB
    UI->>BFF: POST /v1/video/sessions { mode, region }
    BFF-->>UI: { sessionId, transport: "webrtc-livekit", roomName }
    alt Mode = Lab Report
        User->>UI: Tap "Save to Record"
        UI->>Vault: Create sample OCR draft -> showFhirReviewSheet()
        Vault-->>UI: Saved HealthRecord -> pop(VideoSnapshotResult)
    else Mode = Symptom Check / Review Meds
        User->>UI: Tap "Save to Chat"
        UI->>BFF: POST /v1/video/sessions/{sid}/analyze
        BFF-->>UI: { safetyVerified: true, finding }
        UI->>BFF: POST /v1/video/sessions/{sid}/save
        BFF-->>UI: { saved: true, summary }
        UI-->>User: Pop VideoSnapshotResult into Ask DrGodly chat
    end
```

---

## 5. Multi-Region Localization Architecture

Region state is managed centrally in Flutter via `regionConfigProvider` (`DrGodlyRegion`) and passed per-request to backend endpoints:

| Enum Value | `code` | `label` | Emergency Number | Insurance Scheme | Clinical Units | Sync Adapter |
| --- | --- | --- | --- | --- | --- | --- |
| `DrGodlyRegion.usGlobal` | `US` | `US / Global` | `911` | `PPO / HSA-FSA` | `mg/dL` | `MyChart / Apple Health` |
| `DrGodlyRegion.inAbha` | `IN` | `IN / ABHA` | `108` | `ABHA / Cashless TPA` | `mg/dL` | `ABHA / ABDM HIE` |
| `DrGodlyRegion.ukNhs` | `UK` | `UK / NHS` | `999` | `NHS / Private` | `mmol/L` | `NHS App GP Connect` |
| `DrGodlyRegion.euEhic` | `EU` | `EU / EHIC` | `112` | `EHIC / Regional` | `mmol/L` | `EU Patient Summary` |
| `DrGodlyRegion.mena` | `MENA` | `MENA / HIE` | `998` | `DHA / Thiqa / Insurance` | `mmol/L` | `NABIDH / Malaffi / NPHIES` |

---

## 6. Concurrency, Resilience & Timeout Design

- **Fail-fast connect timeouts:** All backend HTTP clients use `httpx.Timeout(settings.http_timeout_seconds, connect=settings.upstream_connect_timeout_seconds)` where `upstream_connect_timeout_seconds` defaults to `0.5s`. On loopback or Docker networks healthy services connect in `<10ms`, while unreachable optional services fail quickly instead of stalling for Windows TCP retry windows (~2.3s per call).
- **Parallel fan-out (`asyncio.gather`):**
  - `GET /health` checks all 4 upstream services concurrently (~0.7s vs. 8.3s sequential).
  - `GET /v1/records/export` fetches `observations`, `medication-statements`, and `conditions` concurrently (~0.58s vs. 7.0s sequential).
  - `FhirContextQueryAgent.get_clinical_snapshot()` fetches `observations`, `medication-statements`, `conditions`, and `allergy-intolerances` concurrently.
  - `WearableRollupAgent.write_nightly_rollup()` submits HR and SpO2 `Observation` writes concurrently (~0.56s vs. 4.6s sequential).
- **Client-side resilience:** `DrGodlyApiClient` defaults to `8s` timeout (`12s` for multipart uploads), swallows connection failures gracefully, and returns `null` so UI screens fall back to seeded prototype state cleanly.
