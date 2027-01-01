# 06 · Operations, Deployment & Runbook

Practical engineering runbook for setting up, running, building, containerizing, and troubleshooting DrGodly PHA on Windows PowerShell and Docker.

---

## 1. Prerequisites

| Tool | Minimum / Verified Version | Purpose |
| --- | --- | --- |
| Python | `>=3.12` (verified `3.12.13`) | Backend runtime |
| `uv` | `0.11.x` | Fast Python package & venv manager |
| Flutter SDK | Dart `>=3.10.0 <4.0.0` | Client UI, web/mobile builds, tests |
| Docker Desktop | Optional | Full multi-service stack (`postgres`, `redis`, `refer/*`) |

---

## 2. Local Development Quickstart (Windows PowerShell)

### 2.1 Backend (`server/`)
```powershell
cd "d:\Kalyan\DrGodly PHA\server"
Copy-Item .env.example .env    # optional; defaults use SQLite locally
uv sync
uv run pytest -v
uv run uvicorn app.main:app --reload --port 8080
```
Verify:
- Health: `http://localhost:8080/health`
- Swagger UI: `http://localhost:8080/docs`
- OpenAPI JSON: `http://localhost:8080/openapi.json`

To run against a clean temporary SQLite DB without mutating `server/drgodly_local.db`:
```powershell
$env:DATABASE_URL="sqlite+aiosqlite:///./tmp_dev.db"
uv run uvicorn app.main:app --host 127.0.0.1 --port 8080
```

### 2.2 Flutter Client (`app/`)
```powershell
cd "d:\Kalyan\DrGodly PHA\app"
flutter pub get
flutter analyze --no-pub
flutter test

# Regenerate Freezed / JSON serialization code after model edits
dart run build_runner build --delete-conflicting-outputs

# Run on Web (Chrome) pointing at local backend
flutter run -d chrome --dart-define=DRGODLY_API_URL=http://localhost:8080

# Run on Android Emulator (host loopback alias)
flutter run --dart-define=DRGODLY_API_URL=http://10.0.2.2:8080
```

---

## 3. Production & Multi-Target Builds

```powershell
cd "d:\Kalyan\DrGodly PHA\app"

# Web build (CanvasKit; Wasm dry run verified clean)
flutter build web --no-pub --dart-define=DRGODLY_API_URL=https://api.example.com

# Serve locally built web app for smoke testing
python -m http.server 8090 --bind 127.0.0.1 --directory ".\build\web"

# Android Release APK -> app/build/app/outputs/flutter-apk/app-release.apk
flutter build apk --release --dart-define=DRGODLY_API_URL=https://api.example.com
```

---

## 4. Docker Compose Topology (`docker-compose.yml`)

Project name: `drgodly-platform`.

| Service | Image / Build Context | Host:Container Port | Profile | Healthcheck / Notes |
| --- | --- | --- | --- | --- |
| `drgodly-db` | `postgres:16-alpine` | `5438:5432` | default | `pg_isready -U drgodly -d drgodly`; volume `drgodly_pg_data` |
| `drgodly-server` | `./server/Dockerfile` | `8080:8080` | default | HTTP GET `/health` every 30s; waits for `drgodly-db` healthy |
| `fhir-db` | `postgres:15-alpine` | `5436:5432` | default | `pg_isready -U user -d fhir-server`; volume `fhir_pg_data` |
| `fhir-redis` | `redis:7-alpine` | `6381:6379` | default | `redis-cli ping` |
| `fhir-server` | `./refer/fhir-server` | `8000:8000` | default | Runs `alembic upgrade head && uvicorn app.main:app` |
| `fhir-mcp` | `./refer/fhir/fhir-mcp` | `8002:8002` | `mcp` | Reads `OPENAPI_SPEC=http://fhir-server:8000/openapi.json` |
| `bezs-iam` | `./refer/bezs-iam` | `5001:5001` | `full` | BetterAuth / OIDC / JWKS server |
| `filenest-backend` | `./refer/bezs-filenest/backend` | `8003:8000` | `full` | Object storage & AV scan backend |
| `bezs-hms` | `./refer/bezs-hms` | `4000:4000` | `full` | Clinician / hospital portal |

```powershell
# Core stack (requires ./refer/fhir-server to be cloned first)
docker compose up -d --build

# Core + MCP tools
docker compose --profile mcp up -d --build

# Full platform (adds IAM, FileNest, HMS)
docker compose --profile mcp --profile full up -d --build

# Inspect & tail logs
docker compose ps
docker compose logs -f drgodly-server

# Tear down (append -v to wipe Postgres volumes)
docker compose down
```

---

## 5. Troubleshooting Guide

| Symptom | Root Cause | Fix |
| --- | --- | --- |
| `error: uv trampoline failed to canonicalize script path` | `.venv` was created before the repo folder was renamed (e.g., `PHA-main` → `DrGodly PHA`), leaving stale paths in script launchers. | Run `uv sync --offline --reinstall-package pytest --reinstall-package uvicorn` (or delete `.venv` and run `uv sync`), or invoke `.\.venv\Scripts\python.exe -m pytest -v`. |
| Slow API responses (>2s per upstream) on Windows when `refer/` is offline | Windows TCP loopback connection-refused delay (~2.3s) combined with sequential HTTP calls. | Fixed via `UPSTREAM_CONNECT_TIMEOUT_SECONDS=0.5` and `asyncio.gather()` fan-out. Verify `config.py` isn't overridden in `.env`. |
| `flutter-view` renders `0px x 0px` on small headless browser pane | Viewport initialized before layout settled (`742×644`). | Resize browser viewport (e.g., `1280×800`) or trigger a window resize event to force CanvasKit layout. |
| `INTEGRITY_ERROR: Surface ... already exists` in Flutter console | Re-calling `createSurface` on an existing `MessageProcessor` surface ID during rebuilds. | Fixed in `app/lib/a2ui/drgodly_a2ui_surfaces.dart` via signature deduplication and `_createdSurfaceIds` tracking. |
| Browser console CORS errors when calling `:8080` | `CORS_ORIGINS` env var restricted in `.env`. | Ensure origin is listed in `CORS_ORIGINS` JSON array (e.g., `["http://localhost:8090","http://127.0.0.1:8090"]`) or `["*"]` in dev. |
| `docker ps` fails with `open //./pipe/dockerDesktopLinuxEngine` | Docker Desktop daemon is not started. | Start Docker Desktop before running `docker compose up`. |
| `PowerShell` fails on `&&` / `||` | Windows PowerShell 5.1 does not support bash chaining operators. | Use `;` and check `$LASTEXITCODE`, or use PowerShell 7 (`pwsh`). |

---

## 6. Production Hardening Checklist

Before deploying outside local development:

1. **Enforce strict JWT validation** in `server/app/agents/guardrails.py` (`assert_fhir_write_allowed`) — reject `bearer_token=None` when `ENVIRONMENT == "production"` and validate JWT signature against `bezs-iam` JWKS.
2. **Replace `CORS_ORIGINS=["*"]`** with explicit allowed web/mobile origins and disable `allow_credentials=True` unless scoped.
3. **Replace in-memory stores** (`records._DRAFTS`, `records._VAULT_RECORDS`, `video._SESSIONS`) with PostgreSQL tables / Redis TTL entries so multi-worker deployments stay consistent.
4. **Add Alembic migrations** for `server/app/db.py` instead of relying on `Base.metadata.create_all()`.
5. **Replace deterministic prototype stubs** with real pipelines:
   - OCR extraction in `POST /v1/records/uploads` (currently returns 3 static biomarkers).
   - Video AI multimodal inference in `POST /v1/video/sessions/{id}/analyze`.
   - Official WHO/CDC LMS z-score tables in `POST /v1/clinical/growth-percentile`.
   - External DrugBank / RxNav DDI dataset in `POST /v1/clinical/ddi-check`.
   - Real FHIR/ABDM/NHS/MyChart/EU adapters in `POST /v1/records/sync/{source}`.
6. **Observability & Audit:** Emit structured logs without raw PHI, request correlation IDs, OpenTelemetry traces, and immutable audit entries for every clinical write and emergency alert.
7. **Secrets Management:** Inject `DATABASE_URL`, `SERVICE_BEARER_TOKEN`, and upstream URLs via secret manager / orchestrator rather than `.env` files.
8. **Tune `UPSTREAM_CONNECT_TIMEOUT_SECONDS`:** Increase from `0.5s` to `2.0s–3.0s` in cross-AZ/multi-region cloud deployments.
