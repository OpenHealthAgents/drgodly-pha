# DrGodly PHA — Comprehensive Technical Documentation

> As-built engineering reference for **DrGodly (Personal Health Assistant)** covering the Flutter client (`app/`), FastAPI Backend-for-Frontend (`server/`), FHIR R4 interoperability layer, AI safety guardrails, data contracts, operations, and QA verification.

> **Relationship to `drgodly-backend-analysis/`:** The existing [`drgodly-backend-analysis/`](../drgodly-backend-analysis/README.md) directory captures the pre-implementation architectural study, UI feature inventory, FHIR server gap analysis, and contract proposals. This `docs/` suite documents the **implemented, verified codebase** and its live behavior as of January 2027.

---

## Documentation Suite Map

| Document | Scope | Key Contents |
| --- | --- | --- |
| [**01 · System Architecture**](01-system-architecture.md) | Full-stack design & runtime modes | 3-plane separation, component topology, sequence diagrams (Auth, Records Saga, Chat Guardrail, Wearable Rollup, Video AI), offline fallback architecture, localization model (`US`/`IN`/`UK`/`EU`), security & privacy posture |
| [**02 · Backend API Reference**](02-backend-api-reference.md) | Complete REST contract (all 38 OpenAPI paths) | Every endpoint across `root`, `health`, `auth`, `chat`, `records`, `manager`, `devices`, `care`, `video`, and `clinical`; Pydantic request/response schemas, query/header parameters, status codes, persistence side effects, offline behavior, and PowerShell/curl examples |
| [**03 · Backend Internals**](03-backend-internals.md) | `server/app/` deep dive | Configuration & timeouts, async SQLAlchemy ORM (`erDiagram` + table definitions), upstream HTTP clients (`fhir_client`, `iam_client`, `filenest_client`, `hms_client`, `dual_mcp_client`), FHIR R4 Saga & compensating deletes, resource translation engine, 4 FHIR agents, and NeMo-style guardrails |
| [**04 · Flutter Client Architecture**](04-flutter-architecture.md) | `app/lib/` deep dive | App bootstrap, `DrGodlyShell` layout & navigation, Riverpod state graph, `DrGodlyApiClient`, A2UI v1.0 surface renderer & lifecycle deduplication, Freezed/JSON models, conditional web/stub modules (Camera & Voice), design system & Elder Mode, and full screen/subscreen/widget catalog |
| [**05 · Data Models & FHIR Mapping**](05-data-models-and-fhir-mapping.md) | Cross-layer contracts & clinical rules | Side-by-side mapping across Flutter models, FastAPI Pydantic schemas, SQLAlchemy tables, and FHIR R4 resources; code systems (LOINC, RxNorm, CVX, ICD-10-CM, SNOMED); unit conversions (`mg/dL` ↔ `mmol/L`); deterministic pediatric fever triage, growth percentile, DDI rules, and regional vaccine schedules |
| [**06 · Operations, Deployment & Runbook**](06-operations-deployment-and-runbook.md) | Dev setup, Docker & builds | Windows PowerShell setup (`uv` + Flutter), Docker Compose topology/profiles/volumes/healthchecks, environment variable matrix, build commands (Web, Wasm, Android APK, iOS), troubleshooting matrix, and production hardening checklist |
| [**07 · Testing & QA Guide**](07-testing-and-qa-guide.md) | Automated & live E2E verification | Backend `pytest` suite, Flutter widget & regression tests, 64-check live API E2E matrix, browser verification findings, latency benchmarks (before vs. after optimization), technical debt registry, and CI workflow template |

---

## System Snapshot

| Attribute | Value |
| --- | --- |
| **Client** | Flutter (`sdk: ">=3.10.0 <4.0.0"`), Material 3, Riverpod 3.5, Freezed 3.1/4.0, A2UI (`a2ui_core` 0.9, `a2ui_flutter` 0.5) |
| **Backend BFF** | FastAPI (`>=0.115.0`), Python `>=3.12`, Uvicorn, Pydantic v2, HTTPX async, SQLAlchemy 2.0 asyncio |
| **Persistence** | PostgreSQL 16 (`asyncpg`) in Docker Compose; SQLite (`aiosqlite:///./drgodly_local.db`) locally |
| **API Surface** | 38 OpenAPI paths under `/` and `/v1/*` (zero duplicate routes) |
| **Upstream `refer/` Services** | `bezs-iam` (`:5001`), `fhir-server` (`:8000`), `fhir-mcp` (`:8002`), `bezs-filenest` (`:8003`), `bezs-hms` (`:4000`) |
| **Supported Regions** | `US` (911, `mg/dL`), `IN` (108, `mg/dL`, ABHA/ABDM), `UK` (999, `mmol/L`, NHS), `EU` (112, `mmol/L`, IPS/EHIC), `MENA` (998, `mmol/L`, NABIDH/Malaffi/NPHIES) |
| **Automated Test Status** | Backend: `8/8 pytest` (5.4s) · Flutter: `7/7 widget tests` · `flutter analyze`: 0 issues · Live API E2E: `64/64` (11s) |

---

## Repository Directory Map

```text
DrGodly PHA/
├── app/                              # Flutter client (Web / Android / iOS / Desktop)
│   ├── lib/
│   │   ├── main.dart                 # Entrypoint, ProviderScope, DrGodlyShell (460px desktop frame)
│   │   ├── a2ui/                     # A2UI v1.0 payload builders & stateful surface widget
│   │   ├── core/api_client.dart      # Singleton HTTP client with graceful offline fallback
│   │   ├── features/
│   │   │   ├── auth/                 # AuthNotifier, AuthScreen (Sign In / Sign Up / Guest / SSO)
│   │   │   ├── health_records/       # Freezed models, vault provider, picker, upload/review/detail sheets
│   │   │   └── onboarding/           # 3-step OnboardingScreen (Region, Elder Mode, Wearables/Records)
│   │   ├── models/drgodly_models.dart# Core domain models & DrGodlyStaticData seeds
│   │   ├── providers/app_providers.dart # RegionConfig, ElderMode, ShellNavigation Riverpod notifiers
│   │   ├── screens/                  # Ask DrGodly, Manager, Devices, Care, Video AI + subscreens/
│   │   ├── theme/drgodly_theme.dart  # Design tokens (DrGodlyColors) & Material 3 theme builder
│   │   └── widgets/                  # Charts, Profile modal, conditional web/stub camera & voice
│   ├── test/                         # auth_test.dart, health_records_test.dart, widget_test.dart
│   ├── web/                          # Flutter web host assets
│   └── pubspec.yaml                  # Dart dependencies & build_runner/freezed/json_serializable
├── server/                           # FastAPI Backend-for-Frontend (:8080)
│   ├── app/
│   │   ├── main.py                   # FastAPI app, CORS, lifespan init_db(), / and /health
│   │   ├── config.py                 # Pydantic BaseSettings (env vars & timeouts)
│   │   ├── db.py                     # Async SQLAlchemy engine, session maker & 6 ORM models
│   │   ├── agents/                   # guardrails.py, mcp_client.py, fhir_agents.py (4 FHIR agents)
│   │   ├── clients/                  # fhir_client.py, iam_client.py, filenest_client.py, hms_client.py
│   │   └── routers/                  # auth, chat, records, manager, devices, care, video, clinical
│   ├── tests/test_bff.py             # Smoke test suite (8 async/TestClient tests)
│   ├── Dockerfile                    # python:3.12-slim + uv runtime image
│   ├── pyproject.toml                # Project metadata, runtime/dev deps, pytest config
│   └── .env.example                  # Sample environment variables
├── docs/                             # As-built technical documentation (this suite)
├── drgodly-backend-analysis/         # Pre-build architecture, FHIR gap analysis & contract specs
├── agent/                            # Reserved placeholder for standalone AI Agent Orchestrator
├── kestra/                           # Reserved placeholder for Kestra wearable rollup pipelines
├── docker-compose.yml                # Orchestrates core stack + mcp & full profiles
└── README.md                         # Top-level quickstart
```

---

## Quick Reading Paths

- **New Backend Engineer:** Start with [01 · System Architecture](01-system-architecture.md) → [03 · Backend Internals](03-backend-internals.md) → [02 · Backend API Reference](02-backend-api-reference.md).
- **New Flutter Engineer:** Start with [04 · Flutter Client Architecture](04-flutter-architecture.md) → [05 · Data Models & FHIR Mapping](05-data-models-and-fhir-mapping.md) → [07 · Testing & QA Guide](07-testing-and-qa-guide.md).
- **DevOps / SRE:** Start with [06 · Operations, Deployment & Runbook](06-operations-deployment-and-runbook.md) → [01 · System Architecture](01-system-architecture.md).
- **QA / Clinical Safety Reviewer:** Start with [07 · Testing & QA Guide](07-testing-and-qa-guide.md) → [05 · Data Models & FHIR Mapping](05-data-models-and-fhir-mapping.md) (§ Clinical Rules & Safety).
