# 02 · Backend API Reference

Complete REST API specification for `drgodly-server` (`server/app/main.py`, base URL default `http://localhost:8080`). Interactive OpenAPI/Swagger documentation is served at `/docs` and the machine-readable schema at `/openapi.json`.

- **Total OpenAPI paths:** 38 (verified duplicate-free)
- **Authentication:** Optional `Authorization: Bearer <token>` header forwarded to upstream `bezs-iam`, `fhir-server`, `fhir-mcp`, and `bezs-filenest`.
- **Content Types:** `application/json` (default) and `multipart/form-data` (`POST /v1/records/uploads`).
- **CORS:** Configured via `settings.cors_origins` (default `["*"]`, `allow_credentials=True`, all methods & headers).

---

## Quick Endpoint Index

| Group | Method | Path | Summary |
| --- | --- | --- | --- |
| Core | `GET` | `/` | Service metadata & links |
| Core | `GET` | `/health` | Concurrent health check of 4 upstream services |
| Auth | `POST` | `/v1/auth/sign-in` | Sign in via `bezs-iam` (fallback `local-dev`) + link FHIR Patient |
| Auth | `POST` | `/v1/auth/sign-up` | Register via `bezs-iam` (fallback `local-dev`) + link FHIR Patient |
| Auth | `POST` | `/v1/auth/guest` | Create guest descriptor (no server-side FHIR access) |
| Auth | `GET` | `/v1/auth/me` | Fetch current IAM session & FHIR `patients/me` |
| Auth | `GET` | `/v1/auth/family` | List linked family/child profiles from DB |
| Auth | `POST` | `/v1/auth/family` | Persist a new family/child link in DB |
| Chat | `POST` | `/v1/chat/sessions/{session_id}/messages` | Send chat message through Emergency Rail + Context Agent |
| Records | `POST` | `/v1/records/uploads` | Multipart upload to FileNest & create extraction draft |
| Records | `GET` | `/v1/records/drafts/{draft_id}` | Fetch in-memory extraction draft |
| Records | `POST` | `/v1/records/drafts/{draft_id}/confirm` | Translate draft to FHIR R4 resources, run Saga, persist to DB |
| Records | `GET` | `/v1/records` | List/filter vault records (merges DB + optional FHIR bundle) |
| Records | `GET` | `/v1/records/export` | Export FHIR R4 `Bundle` (`type: document`) |
| Records | `POST` | `/v1/records/sync/{source}` | Import regional EMR summary (`abha`, `mychart`, `nhs`, `eu`, `mena`) |
| Records | `GET` | `/v1/records/terminology/search` | Proxy FHIR terminology search (LOINC, SNOMED, ICD-10-CM, RxNorm) |
| Records | `POST` | `/v1/records/validate` | Proxy FHIR resource validation (`OperationOutcome`) |
| Manager | `GET` | `/v1/manager/habits` | List persisted habits ordered by `created_at` |
| Manager | `POST` | `/v1/manager/habits` | Create a habit reminder in DB |
| Manager | `POST` | `/v1/manager/habits/{habit_id}/toggle` | Toggle habit completion status in DB |
| Manager | `POST` | `/v1/manager/nutrition/meals` | Log a meal entry in DB |
| Manager | `POST` | `/v1/manager/nutrition/hydration` | Log hydration delta (mL) & return cumulative sum |
| Manager | `POST` | `/v1/manager/family/fever-triage` | Deterministic weight-based pediatric fever dosing |
| Devices | `GET` | `/v1/devices` | List FHIR `Device` resources for patient (or fallback) |
| Devices | `POST` | `/v1/devices/{device_type}/pair` | Acknowledge device pairing |
| Devices | `POST` | `/v1/devices/sync` | Acknowledge device sync |
| Devices | `POST` | `/v1/devices/rollup` | Kestra webhook: write nightly HR/SpO2 rollups to FHIR |
| Care | `GET` | `/v1/care/doctors` | Search FHIR `PractitionerRole` resources |
| Care | `GET` | `/v1/care/hospitals` | Search FHIR `Location` resources (optional geo `near`) |
| Care | `POST` | `/v1/care/consults` | Book consult (attempts FHIR `Appointment` creation) |
| Care | `GET` | `/v1/care/pharmacy/refills` | Search active FHIR `MedicationRequest` resources |
| Care | `POST` | `/v1/care/pharmacy/refills/{refill_id}/order` | Confirm medication refill order |
| Care | `GET` | `/v1/care/coverage` | Search active FHIR `Coverage` resources |
| Video | `POST` | `/v1/video/sessions` | Initialize LiveKit/WebRTC video AI session |
| Video | `POST` | `/v1/video/sessions/{session_id}/analyze` | Multimodal analysis stub by mode (`Med`, `Lab`, `Symptom`) |
| Video | `POST` | `/v1/video/sessions/{session_id}/save` | Save session snapshot summary |
| Clinical | `POST` | `/v1/clinical/ddi-check` | Deterministic drug-drug interaction check |
| Clinical | `GET` | `/v1/clinical/immunizations/schedule` | Regional CVX immunization schedule |
| Clinical | `POST` | `/v1/clinical/growth-percentile` | Approximate WHO/CDC pediatric growth percentile |
| Clinical | `POST` | `/v1/clinical/notifications/register` | Persist FCM/APNs device push token in DB |

*(Note: `/` and `/health` are root routes; the remaining 36 routes live under `/v1`. OpenAPI counts 38 unique path keys because `/v1/manager/habits` and `/v1/auth/family` share paths across `GET`/`POST`.)*

---

## 1. Core Endpoints (`server/app/main.py`)

### `GET /`
Returns service metadata.
```json
{
  "service": "DrGodly Backend",
  "status": "ok",
  "docs": "/docs",
  "health": "/health",
  "api_prefix": "/v1"
}
```

### `GET /health`
Concurrently probes all 4 upstream services via `asyncio.gather()` (connect timeout `0.5s`, read timeout `2.0s`). Always returns `200 OK` for the BFF itself even if upstreams are offline.
```json
{
  "status": "ok",
  "service": "drgodly-server",
  "upstreams": {
    "bezs_iam": { "reachable": false, "error": "..." },
    "fhir_server": { "reachable": false, "error": "..." },
    "bezs_filenest": { "reachable": false, "error": "..." },
    "bezs_hms": { "reachable": false, "error": "..." }
  }
}
```

---

## 2. Auth & Family Links (`server/app/routers/auth.py`)

### `POST /v1/auth/sign-in`
**Request body (`SignInRequest`):**
| Field | Type | Required | Default | Constraints |
| --- | --- | --- | --- | --- |
| `email` | `EmailStr` | Yes | — | Valid email format (`422` otherwise) |
| `password` | `str` | Yes | — | Length `>= 6` (`422` otherwise) |
| `country` | `str` | No | `"US"` | Passed to FHIR Patient creation |

**Response (`200 OK`, `AuthUserResponse`):**
```json
{
  "id": "usr_1798769091494",
  "full_name": "Alex",
  "email": "alex@drgodly.health",
  "phone": null,
  "is_guest": false,
  "patient_id": null,
  "access_token": null,
  "iam_source": "local-dev"
}
```
- When `bezs-iam` responds `200`, `iam_source` is `"bezs-iam"` and `access_token` carries the issued token.
- Calls `fhir_client.get_or_create_patient_me()` to link or create a FHIR `Patient` resource.

### `POST /v1/auth/sign-up`
**Request body (`SignUpRequest`):**
| Field | Type | Required | Default | Constraints |
| --- | --- | --- | --- | --- |
| `full_name` | `str` | Yes | — | Non-empty after `.strip()` (`422` otherwise) |
| `email` | `EmailStr` | Yes | — | Valid email format |
| `password` | `str` | Yes | — | Length `>= 6` |
| `phone` | `str \| null` | No | `null` | Added as FHIR mobile `telecom` entry |
| `country` | `str` | No | `"US"` | Added to FHIR `Patient.address[0].country` |

Returns `AuthUserResponse` (`200 OK`).

### `POST /v1/auth/guest`
Returns a static guest identity with `is_guest: true`, `patient_id: null`, and `iam_source: "guest"`.

### `GET /v1/auth/me`
- **Header:** `Authorization: Bearer <token>` (optional).
- Calls `iam_client.get_session(token)` and `fhir_client.search("patients/me", token=token)`.
- **Response (`200 OK`):** `{ "authenticated": bool, "session": dict | null, "patient": dict | null }`.

### `GET /v1/auth/family`
- **Query:** `guardian_user_id: str = "usr_default"`
- **Persistence:** Reads `family_links` table filtered by `guardian_user_id`.
- **Response (`200 OK`):** `{ "members": [{ "id", "childPatientId", "childName", "relationship" }] }`.

### `POST /v1/auth/family`
- **Request (`FamilyMemberRequest`):**
  - `guardianUserId: str = "usr_default"`
  - `childName: str` (required)
  - `relationship: str = "parent"`
- **Persistence:** Inserts a `FamilyLinkRow` with generated `id` (`fam_<ms>`) and `child_patient_id` (`100<10..909>`).
- **Response (`200 OK`):** `{ "id", "childPatientId", "childName", "relationship" }`.

---

## 3. Ask DrGodly Chat (`server/app/routers/chat.py`)

### `POST /v1/chat/sessions/{session_id}/messages`
- **Path:** `session_id: str`
- **Header:** `Authorization: Bearer <token>` (optional)
- **Request (`ChatMessageRequest`):**
  - `message: str` (required)
  - `region: str = "US"` (`"US"`, `"IN"`, `"UK"`, `"EU"`)
  - `patient_id: str | null = null`

**Emergency Short-Circuit Response (`200 OK`):** Triggered when lowercased `message` contains any keyword in `("chest pain", "suicide", "suicidal", "stroke", "can't breathe", "unconscious")`.
```json
{
  "sessionId": "default",
  "agent": "Safety Guard (NeMo Rail)",
  "safetyVerified": true,
  "emergency": true,
  "emergencyNumber": "108",
  "reply": "Potential emergency detected. Please call 108 or seek immediate emergency medical care right away.",
  "a2ui": { "type": "emergency", "number": "108" }
}
```

**Standard Response (`200 OK`):**
```json
{
  "sessionId": "default",
  "agent": "FHIR Clinical Context & Query Agent",
  "safetyVerified": true,
  "emergency": false,
  "reply": "Received: 'How is my sleep?'. Clinical context source: none.",
  "contextSource": "none"
}
```
Possible `contextSource` values: `"none"`, `"fhir-mcp"`, `"fhir-server"`, `"offline-cache"`.

---

## 4. Health Records Vault (`server/app/routers/records.py`)

### `POST /v1/records/uploads`
- **Content-Type:** `multipart/form-data`
- **Form Fields:**
  - `file`: `UploadFile` (required)
  - `source_type`: `str = "pdfOrFile"`
- **Header:** `Authorization: Bearer <token>` (optional)
- **Flow:** Calls `filenest_client.init_and_upload()`. Stores an extraction draft in process-local `_DRAFTS[draft_id]` with 3 sample biomarkers (`LDL Cholesterol`, `HDL Cholesterol`, `HbA1c`).
- **Response (`200 OK`):** Draft object with `draftId`, `status: "pendingReview"`, `documentTitle`, `documentType: "labReports"`, `reportDate`, `facilityName`, `fileName`, `fileSizeBytes`, `sourceType`, `storage`, and `items[]`.

### `GET /v1/records/drafts/{draft_id}`
- Returns the in-memory draft object from `_DRAFTS` (`200 OK`), or `404 Not Found` (`{"detail": "Draft not found"}`).
- **Caveat:** `_DRAFTS` is process-local memory and does not survive server restarts.

### `POST /v1/records/drafts/{draft_id}/confirm`
- **Request (`ConfirmDraftRequest`):**
  - `draftId: str`
  - `documentTitle: str`
  - `documentType: str = "labReports"` (`labReports`, `prescriptions`, `vaccines`, `dischargeSummaries`, `imaging`)
  - `reportDate: str = "2026-12-14"`
  - `facilityName: str = "Patient Uploaded"`
  - `sourceLabel: str = "PDF Upload"`
  - `fileName: str | null = null`
  - `fileUrl: str | null = null`
  - `patientId: str | null = null` (defaults to `"10001"` when constructing FHIR references)
  - `items: list[ExtractedItemInput] = []` (`id`, `name`, `code`, `codeSystem`, `value`, `unit`, `referenceRange`, `flag`, `confidence`)
- **Side Effects:**
  1. Translates payload via `_build_fhir_resources()` into `DocumentReference` + item resources.
  2. Attempts Saga commit with `Provenance` via `ingestion_agent.commit_verified_resources()`. On upstream error, keeps `fhirMode: "local-fallback"`.
  3. Prepends to `_VAULT_RECORDS` and persists `VaultRecordRow` in SQLAlchemy DB (`vault_records`).
- **Response (`200 OK`):** `{ "id", "draftId", "title", "category", "reportDate", "facilityName", "sourceLabel", "fileName", "items", "fhirMode", "fhirResources" }`.

### `GET /v1/records`
- **Query Params:** `category: str | null`, `q: str | null`, `patient_id: str | null`
- **Header:** `Authorization: Bearer <token>` (optional)
- Queries `fhir-server` `document-references` when `patient_id` is supplied, loads `VaultRecordRow` rows ordered newest-first (falling back to `_VAULT_RECORDS` if empty), applies case-insensitive filtering by `category` and `q` (matches `title` or `facilityName`).
- **Response (`200 OK`):** `{ "records": [...], "fhirBundle": dict | null }`.

### `GET /v1/records/export`
- **Query Params:** `patient_id: str = "10001"`
- Fetches `observations`, `medication-statements`, and `conditions` **concurrently** via `asyncio.gather()`.
- **Response (`200 OK`):** Standards-compliant FHIR R4 `Bundle` (`type: "document"`, `timestamp`, `total`, `entry[]`).

### `POST /v1/records/sync/{source}`
- **Path:** `source` (`abha`, `mychart`, `nhs`, `eu`, or arbitrary custom key)
- **Query:** `patient_id: str = "10001"`
- Persists a synthetic synced `VaultRecordRow` (`fhir_mode: "synced-adapter"`) containing an HbA1c observation (`LOINC 4548-4`, `5.4 %`).
- **Response (`200 OK`):** `{ "synced": true, "source": "<label>", "record": { ... } }`.

### `GET /v1/records/terminology/search`
- **Query:** `q: str` (required), `system: str | null = null`
- Proxies `GET {FHIR_SERVER_URL}/api/v1/terminology/search`.
- **Response (`200 OK`):** `{ "source": "fhir-server" | "offline-fallback", "results": [...] }`.

### `POST /v1/records/validate`
- **Body:** Arbitrary FHIR R4 resource JSON (`dict[str, Any]`).
- Proxies `POST {FHIR_SERVER_URL}/api/v1/validate/`.
- **Response (`200 OK`):** `{ "source": "fhir-server" | "offline-fallback", "outcome": OperationOutcome }`.

---

## 5. Manager (`server/app/routers/manager.py`)

| Method & Path | Params / Body | Persistence | Response (`200 OK`) |
| --- | --- | --- | --- |
| `GET /v1/manager/habits` | — | Reads `habits` ordered by `created_at` | `{ "habits": [{ "id", "title", "timeLabel", "category", "completed" }] }` |
| `POST /v1/manager/habits` | `{ title, timeLabel="20:00", category="Wellness" }` | Inserts `HabitRow` | `{ "id", "title", "timeLabel", "category", "completed": false }` |
| `POST /v1/manager/habits/{habit_id}/toggle` | Query `completed: bool = true` | Updates `HabitRow.completed` if found | `{ "id", "completed" }` |
| `POST /v1/manager/nutrition/meals` | `{ name, kcal, proteinGrams, timeLabel="Now" }` | Inserts `MealRow` | `{ "id", "name", "kcal", "proteinGrams", "timeLabel" }` |
| `POST /v1/manager/nutrition/hydration` | `{ deltaMl: int = 250 }` | Inserts `HydrationRow`, sums `delta_ml` | `{ "addedMl", "totalDeltaMl" }` |
| `POST /v1/manager/family/fever-triage` | `{ weightKg: float, temperatureC: float, ageMonths: int = 36 }` | Stateless (deterministic) | See below |

**`POST /v1/manager/family/fever-triage` Response Example (`14.0 kg`, `39.2 °C`, `36 months`):**
```json
{
  "weightKg": 14.0,
  "temperatureC": 39.2,
  "highFeverAlert": true,
  "paracetamolDoseMg": 210,
  "paracetamolSchedule": "Every 4–6 hours as needed (max 4 doses / 24h)",
  "ibuprofenDoseMg": 140,
  "ibuprofenSchedule": "Every 6–8 hours (age >= 6 months)",
  "redFlags": [
    "Difficulty breathing or fast breathing",
    "Non-blanching rash or stiff neck",
    "Inconsolable crying, lethargy, or seizures",
    "No wet diapers / tears for 8+ hours"
  ]
}
```
> **Safety invariant:** Never LLM-generated. When `ageMonths < 6`, `ibuprofenDoseMg` is `null` and `ibuprofenSchedule` is `"Not recommended under 6 months"`.

---

## 6. Devices & Open Wearables (`server/app/routers/devices.py`)

| Method & Path | Params / Body | Response (`200 OK`) |
| --- | --- | --- |
| `GET /v1/devices` | Query `patient_id: str \| null` | `{ "source": "fhir-server" \| "prototype-fallback", "bundle": dict \| null }` |
| `POST /v1/devices/{device_type}/pair` | Path `device_type` | `{ "deviceType", "paired": true, "status": "connected" }` |
| `POST /v1/devices/sync` | — | `{ "synced": true, "status": "up-to-date" }` |
| `POST /v1/devices/rollup` | `{ patient_id="10001", resting_hr_mean=null, spo2_nadir=null }` | `{ "agent": "wearable_rollup_agent", "createdCount": int, "observations": [...] }` |

---

## 7. Care Network (`server/app/routers/care.py`)

| Method & Path | Params / Body | Upstream FHIR Call | Response (`200 OK`) |
| --- | --- | --- | --- |
| `GET /v1/care/doctors` | Query `specialty: str \| null` | `practitioner-roles` (`active=true`, `_include`) | `{ "source", "hmsPortalUrl", "bundle" }` |
| `GET /v1/care/hospitals` | Query `lat: float \| null`, `lon: float \| null` | `locations` (`_include=Location:organization`, optional `near=lat\|lon\|25\|km`) | `{ "source", "bundle" }` |
| `POST /v1/care/consults` | `{ doctorName, specialty, slot, mode="Video", patientId=null, attachSummary=true }` | `POST /appointments` if `patientId` provided | `{ "appointmentId", "status": "booked", "doctorName", "slot", "mode", "fhirMode", "hmsPortalUrl" }` |
| `GET /v1/care/pharmacy/refills` | Query `patient_id: str \| null` | `medication-requests` (`status=active`) | `{ "source", "bundle" }` |
| `POST /v1/care/pharmacy/refills/{refill_id}/order` | `{ medicationName, fulfillment="30-min Delivery", patientId=null }` | — | `{ "orderId", "refillId", "medicationName", "fulfillment", "status": "confirmed" }` |
| `GET /v1/care/coverage` | Query `patient_id: str \| null` | `coverages` (`status=active`) | `{ "source", "bundle" }` |

---

## 8. Video AI (`server/app/routers/video.py`)

| Method & Path | Params / Body | Response (`200 OK`) |
| --- | --- | --- |
| `POST /v1/video/sessions` | `{ mode="Symptom Check", region="US" }` | `{ "sessionId", "mode", "transport": "webrtc-livekit", "roomName", "status": "active" }` |
| `POST /v1/video/sessions/{session_id}/analyze` | `{ mode="Symptom Check", notes="" }` | `{ "sessionId", "mode", "safetyVerified": true, "finding" }` |
| `POST /v1/video/sessions/{session_id}/save` | `{ mode="Symptom Check", notes="" }` | `{ "sessionId", "saved": true, "mode", "summary" }` |

Mode-specific analysis output in `analyze_video_frame`:
- `"med"` in mode → Atorvastatin 10 mg & Vitamin D3 2000 IU detection message.
- `"lab"` in mode → Lipid Panel OCR extraction message.
- Default → Mild localized erythema / no acute airway red flags.

---

## 9. Clinical Rules & Push Notifications (`server/app/routers/clinical.py`)

| Method & Path | Params / Body | Persistence | Response (`200 OK`) |
| --- | --- | --- | --- |
| `POST /v1/clinical/ddi-check` | `{ medications: list[str] }` | Stateless | `{ "checkedCount", "hasInteractions", "interactions": [{ "pair", "severity", "note" }] }` |
| `GET /v1/clinical/immunizations/schedule` | Query `region: str = "US"` | Stateless | `{ "region", "schedule": [{ "cvx", "vaccine", "status", "window" }] }` |
| `POST /v1/clinical/growth-percentile` | `{ ageMonths=36, weightKg=14.5, heightCm=96.0 }` | Stateless | `{ "ageMonths", "weightKg", "heightCm", "weightPercentile", "status" }` |
| `POST /v1/clinical/notifications/register` | `{ patientId="10001", platform="android", token }` | Inserts `DeviceTokenRow` | `{ "registered": true, "patientId", "platform" }` |

---

## 10. Quick Smoke Commands (PowerShell)

```powershell
# Health check
Invoke-RestMethod http://localhost:8080/health | ConvertTo-Json -Depth 4

# Emergency guardrail test (India)
Invoke-RestMethod -Method Post -Uri http://localhost:8080/v1/chat/sessions/s1/messages `
  -ContentType "application/json" `
  -Body '{"message":"I have severe chest pain","region":"IN"}' | ConvertTo-Json

# Pediatric fever triage
Invoke-RestMethod -Method Post -Uri http://localhost:8080/v1/manager/family/fever-triage `
  -ContentType "application/json" `
  -Body '{"weightKg":14.0,"temperatureC":39.2,"ageMonths":36}' | ConvertTo-Json

# Drug-drug interaction check
Invoke-RestMethod -Method Post -Uri http://localhost:8080/v1/clinical/ddi-check `
  -ContentType "application/json" `
  -Body '{"medications":["Atorvastatin 10 mg","Clarithromycin 500 mg"]}' | ConvertTo-Json

# Multipart record upload
curl.exe -X POST http://localhost:8080/v1/records/uploads `
  -F "file=@./sample_lab.pdf" -F "source_type=pdfOrFile"
```
