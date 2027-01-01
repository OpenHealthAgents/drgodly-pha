# 07 · Testing, Benchmarks & QA Guide

Complete reference for automated tests, live API/browser E2E testing, measured latency benchmarks, resolved defects, known minor caveats, and CI pipeline configuration.

---

## 1. Test Pyramid Summary

| Layer | Command | Scope | Latest Verified Result |
| --- | --- | --- | --- |
| **Flutter Static Analysis** | `cd app; flutter analyze --no-pub` | Dart lints, unused code, type errors | **0 issues** (`4.9s`) |
| **Flutter Widget & Regression Tests** | `cd app; flutter test --reporter=expanded` | Auth, Onboarding, Records Vault, Emergency A2UI, Region Switch, Manager, Devices, Care | **7/7 passed** (`20s`) |
| **Backend Smoke Tests** | `cd server; uv run pytest -v` | Core BFF routes via `FastAPI TestClient` | **8/8 passed** (`5.4s`, 1 Starlette deprecation warning) |
| **Live API E2E Matrix** | Run script against live Uvicorn `:8080` | All 38 OpenAPI paths, negative `404`/`422` tests, CORS, persistence, latency | **64/64 passed** (`11s`, 0 endpoints >2s) |
| **Flutter Web Build** | `cd app; flutter build web --no-pub --dart-define=DRGODLY_API_URL=http://localhost:8080` | Release CanvasKit build + Wasm dry run | **Passed** (`67.8s`) |
| **Live Browser E2E** | `http://127.0.0.1:8090` → `http://localhost:8080` | Visual rendering, Sign In, Emergency prompt, Region Switch, Onboarding, all tabs | **Passed — 0 console errors** |

---

## 2. Backend Test Suite (`server/tests/test_bff.py`)

Runs with `asyncio_mode = "auto"` (configured in `server/pyproject.toml`). Initializes the SQLite schema via `asyncio.run(init_db())` and exercises `TestClient(app)`.

| Test Function | Endpoints Covered | Key Assertions |
| --- | --- | --- |
| `test_health_endpoint` | `GET /health` | `200`, `status == "ok"`, `upstreams` present |
| `test_guest_auth` | `POST /v1/auth/guest` | `is_guest is True`, `patient_id is None` |
| `test_emergency_short_circuit` | `POST /v1/chat/sessions/s1/messages` | `emergency is True`, `emergencyNumber == "108"` (`IN`) |
| `test_confirm_draft_fallback` | `POST /v1/records/drafts/draft_test/confirm` | Persists draft title & 1 LDL item in fallback mode |
| `test_wearable_rollup_and_export` | `POST /v1/devices/rollup`, `GET /v1/records/export` | `createdCount == 2`, FHIR `Bundle` (`type == "document"`) |
| `test_manager_video_and_care_actions` | `/v1/manager/family/fever-triage`, `/v1/video/sessions/*`, `/v1/care/consults`, `/v1/care/pharmacy/refills/*/order` | High fever alert, `210 mg` paracetamol, OCR finding, booking & refill confirmations |
| `test_terminology_and_validate_endpoints` | `GET /v1/records/terminology/search`, `POST /v1/records/validate` | `results` key, `OperationOutcome` returned |
| `test_clinical_family_and_regional_sync` | `/v1/clinical/ddi-check`, `/immunizations/schedule`, `/growth-percentile`, `/v1/auth/family`, `/v1/records/sync/abha` | DDI `hasInteractions is True`, IN schedule, `weightPercentile`, family member `"Mia"`, `synced is True` |

---

## 3. Flutter Test Suite (`app/test/`)

| File | Tests | Coverage |
| --- | --- | --- |
| `test/features/auth_test.dart` | 2 | Empty Sign In validation → valid Sign In; Sign Up password mismatch validation → valid Sign Up → 3-step Onboarding → main shell |
| `test/features/health_records_test.dart` | 3 | Category chip filtering (`Prescriptions`, `Vaccines`, `All`); Upload sheet → Extraction → Edit biomarker `obs_ldl` (`112 → 98`) → Confirm FHIR Vault write (`Bundle` payload); Elder Mode `1.25x` scale zero overflow |
| `test/widget_test.dart` | 2 | Guest entry flow; full regression test (Emergency prompt `Call 911 Now` → Region switch `US`→`IN` `Call 108 Now` → Profile Onboarding Steps 1–3 → Manager `Family Care` & `Sleep Analysis` → Devices `AI Fitness Band` detail & back → Care `Insurance` dropdown) |

---

## 4. Measured Backend Latency Benchmarks (Offline `refer/` Mode)

Comparing before and after adding `UPSTREAM_CONNECT_TIMEOUT_SECONDS=0.5` and `asyncio.gather()` fan-out (measured on Windows 11 localhost with all 4 `refer/` services offline):

| Endpoint | Before Optimization | After Optimization | Speedup |
| --- | --- | --- | --- |
| `GET /health` | `8311 ms` | `722 ms` | **11.5×** |
| `GET /v1/records/export` | `6957 ms` | `584 ms` | **11.9×** |
| `POST /v1/auth/sign-in` | `5044 ms` | `1066 ms` | **4.7×** |
| `POST /v1/auth/sign-up` | `4769 ms` | `1048 ms` | **4.6×** |
| `POST /v1/devices/rollup` | `4646 ms` | `563 ms` | **8.3×** |
| `POST /v1/records/uploads` | `2666 ms` | `559 ms` | **4.8×** |
| `POST /v1/records/drafts/{id}/confirm` | `2498 ms` | `555 ms` | **4.5×** |
| `GET /v1/care/hospitals` | `2364 ms` | `559 ms` | **4.2×** |
| `GET /v1/care/doctors` | `2342 ms` | `549 ms` | **4.3×** |
| `POST /v1/records/validate` | `2311 ms` | `566 ms` | **4.1×** |
| `GET /v1/records/terminology/search` | `2308 ms` | `551 ms` | **4.2×** |
| **Full 64-Check E2E Suite** | **`49 s`** (12 > 2s) | **`11 s`** (0 > 2s) | **4.5×** |
| **`pytest` Suite (`test_bff.py`)** | **`28.15 s`** | **`5.38 s`** | **5.2×** |

---

## 5. Defects Found & Resolved During E2E QA

| ID | Severity | Issue | Resolution |
| --- | --- | --- | --- |
| `BUG-01` | **Critical** | `INTEGRITY_ERROR: Surface drgodly_sleep_recovery already exists` crashed Ask DrGodly into grey `ErrorWidget` on emergency prompt, region switches, and background rebuilds. | Signature dedup, `_createdSurfaceIds` filtering, `deleteSurface` cleanup, error guard, and proper `dispose()` in `drgodly_a2ui_surfaces.dart`; keyed bubbles/surfaces in `ask_drgodly_screen.dart`. |
| `BUG-02` | **High** | Backend auth (`5.0s`/`4.8s`) exceeded Flutter's `4s` HTTP timeout when `refer/` was offline. | Fast-fail `0.5s` connect timeout + `asyncio.gather()` fan-out + bumped Flutter default timeouts to `8s`/`12s`. |
| `BUG-03` | **Medium** | `POST /consults` and `POST /pharmacy/refills/{refill_id}/order` were each defined 3 times in `server/app/routers/care.py`. | Removed duplicate route blocks; verified `0` duplicate routes via FastAPI route inspection. |
| `BUG-04` | **Medium** | Horizontal clipping of `Family Care` (Manager) and `Insurance` (Care) tabs inside 460px shell frame. | Replaced scrollable `ChoiceChip` rows with full-width `Expanded` pill buttons using `FittedBox`. |
| `BUG-05` | **Medium** | `RenderFlex overflow` defects: `31px` on `_SleepLegend`, `6.4px` on Family Care `_ParentingTile` grid, `191px` on Care → Insurance `DropdownButtonFormField`. | Added `Expanded`/`FittedBox` in `_SleepLegend`, tuned `childAspectRatio` (`1.4 → 1.15`), and set `isExpanded: true` on `DropdownButtonFormField`. |
| `BUG-06` | **Low** | Profile → `Setup & Onboarding` jumped straight to Step 3 (`initialStep: 2`). | Changed to `OnboardingScreen(initialStep: 0)`. |
| `BUG-07` | **Low** | Stale `uv` trampoline launcher in `server/.venv` after directory rename. | Reinstalled `pytest` and `uvicorn` from cache via `uv sync --offline --reinstall-package ...`. |

---

## 6. Known Minor Caveats & Technical Debt Backlog

| Priority | Item | Location | Notes |
| --- | --- | --- | --- |
| Low | Historical emergency chat bubble text stays at original region when switching regions later | `app/lib/screens/ask_drgodly_screen.dart` | Button updates (`Call 911 Now` → `Call 108 Now`), while the already-created bubble's static `a2uiTitle`/`a2uiSubtitle` reflects the region active when sent. |
| Low | `StarletteDeprecationWarning` in `TestClient` | `server/tests/test_bff.py` | Informational warning from `starlette.testclient` with `httpx`. |
| Medium | In-memory stores `_DRAFTS`, `_VAULT_RECORDS`, `_SESSIONS` | `server/app/routers/records.py`, `video.py` | Not durable across restarts or multiple workers; move to Postgres/Redis. |
| Medium | `HealthRecord.toConfirmWritePayload()` uses a transaction `Bundle` shape distinct from `ConfirmDraftRequest` | `health_record_models.dart` vs `records.py` | Unify or document clearly if exposing client-built payloads directly. |
| Medium | `assert_fhir_write_allowed()` allows missing bearer token in dev | `server/app/agents/guardrails.py` | Gate behind `settings.environment == "development"` before production rollout. |
| Low | `flutter_riverpod` / `freezed` unit test coverage | `app/test/` | Add dedicated unit tests for `RegionConfig` unit conversions, `DrGodlyA2uiSurfaceWidget` update paths, and `guardrails.py` edge cases. |

---

## 7. Recommended CI Workflow (GitHub Actions Template)

```yaml
name: drgodly-ci
on: [push, pull_request]

jobs:
  backend:
    runs-on: ubuntu-latest
    defaults: { run: { working-directory: server } }
    steps:
      - uses: actions/checkout@v4
      - uses: astral-sh/setup-uv@v5
      - run: uv sync --frozen
      - run: uv run pytest -v

  flutter:
    runs-on: ubuntu-latest
    defaults: { run: { working-directory: app } }
    steps:
      - uses: actions/checkout@v4
      - uses: subosito/flutter-action@v2
        with: { channel: stable }
      - run: flutter pub get
      - run: flutter analyze --no-pub
      - run: flutter test --reporter=expanded
      - run: flutter build web --no-pub
```
