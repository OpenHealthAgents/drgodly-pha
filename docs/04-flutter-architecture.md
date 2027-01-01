# 04 · Flutter Client Architecture (`app/lib/`)

Comprehensive technical reference for the DrGodly Flutter application (`drgodly_app`, Dart SDK `>=3.10.0 <4.0.0`, Material 3, Riverpod 3.5, Freezed, A2UI v1.0).

---

## 1. Entrypoint & Responsive Shell (`lib/main.dart`)

- **`DrGodlyApp`**: Wraps the app in Riverpod's `ProviderScope` rendering `_DrGodlyAppView`.
- **Auth & Onboarding Gate**:
  1. `auth.status != AuthStatus.authenticated` → `AuthScreen`
  2. `auth.needsOnboarding == true` → `OnboardingScreen` (Sign Up sets `needsOnboarding: true`)
  3. Otherwise → `DrGodlyShell`
- **Desktop/Wide Frame**: On viewports wider than `540px`, `MaterialApp.builder` centers the app in a rounded phone-proportioned container (`maxWidth: 460`, `borderRadius: 24`, `outerBackdrop: #E9ECEF`). On mobile viewports (`<= 540px`), the shell fills edge-to-edge.
- **`DrGodlyShell` Layout**:
  - **Persistent Header**: Brand avatar + `DrGodly` title + active `region.code` chip (`US`/`IN`/`UK`/`EU`) + status indicator (`Personal Health AI · Safety Verified`) + `Live` Video AI pill + Profile avatar button.
  - **Body**: `IndexedStack` keeping all 4 primary tabs mounted (`AskDrGodlyScreen`, `ManagerScreen`, `DevicesScreen`, `CareScreen`) to preserve scroll/chat state across tab switches.
  - **Bottom Navigation Bar**: 5-slot bar with elevated circular center **Video AI** FAB (`tabIndex` 0: Ask DrGodly, 1: Manager, FAB: modal `VideoAiScreen`, 2: Devices, 3: Care).

> **Important `IndexedStack` implication:** Because `AskDrGodlyScreen` stays mounted even while Manager, Devices, or Care is visible, changing global providers (`regionConfigProvider`, `elderModeProvider`) triggers background rebuilds of `AskDrGodlyScreen`. That makes idempotent A2UI surface updates in `DrGodlyA2uiSurfaceWidget` essential (see §5).

---

## 2. Riverpod State Management Graph

| Provider | Type / Class | File | Default State | Key Methods |
| --- | --- | --- | --- | --- |
| `authProvider` | `NotifierProvider<AuthNotifier, AuthState>` | `features/auth/providers/auth_provider.dart` | `AuthStatus.unauthenticated` | `signIn()`, `signUp()`, `signInWithProvider()`, `continueAsGuest()`, `completeOnboarding()`, `signOut()`, `clearError()` |
| `regionConfigProvider` | `NotifierProvider<RegionConfigNotifier, RegionConfig>` | `providers/app_providers.dart` | `DrGodlyRegion.usGlobal` | `selectRegion(r)`, `cycleRegion()`, `formatCholesterol()`, `formatTriglyceride()`, `formatGlucose()` |
| `elderModeProvider` | `NotifierProvider<ElderModeNotifier, bool>` | `providers/app_providers.dart` | `false` | `toggle()`, `set(value)` |
| `shellNavigationProvider` | `NotifierProvider<ShellNavigationNotifier, ShellNavState>` | `providers/app_providers.dart` | `tabIndex: 0, managerSubTab: 0, careSubTab: 0` | `setTab(i)`, `setCareSubTab(i)`, `openRecordsVault()`, `openSleepTab()`, `askAiAboutPrompt(p)`, `clearPendingPrompt()` |
| `healthRecordsProvider` | `NotifierProvider<HealthRecordsNotifier, HealthRecordsState>` | `features/health_records/providers/health_records_provider.dart` | 5 seeded records + async backend fetch | `fetchFromBackend()`, `setCategory()`, `setSearchQuery()`, `confirmAndSaveDraft()`, `createSampleDraft()`, `formatBiomarkerValue()` |
| `filteredHealthRecordsProvider` | `Provider<List<HealthRecord>>` | `features/health_records/providers/health_records_provider.dart` | Derived from `healthRecordsProvider` | Filters by `selectedCategory` and case-insensitive `searchQuery` across title, facility, badge, and item names |
| `recordPickerServiceProvider` | `Provider<RecordPickerService>` | `features/health_records/services/record_picker_service.dart` | `RecordPickerService` instance | Overridable in widget tests (e.g., `_FakeRecordPickerService`) |

---

## 3. HTTP Client (`lib/core/api_client.dart`)

`DrGodlyApiClient.instance` is a singleton wrapper around `package:http`:

- **Base URL:** Compile-time `--dart-define=DRGODLY_API_URL=...` defaulting to `http://localhost:8080` (use `http://10.0.2.2:8080` for Android Emulator).
- **Session State:** Holds mutable `accessToken` and `patientId` (cleared automatically on `AuthNotifier.signOut()`).
- **Headers:** `Content-Type: application/json`, `Accept: application/json`, plus `Authorization: Bearer <accessToken>` when present.
- **Timeouts & Fallback:**
  - `getJson(path, timeout: 8s)` → returns decoded `Map<String, dynamic>?` or `null` on non-2xx / error.
  - `postJson(path, body, timeout: 8s)` → returns decoded map or `null`.
  - `postMultipart(path, filename, bytes, fields, timeout: 12s)` → multipart `file` upload returning decoded map or `null`.
  - Helper wrappers: `searchTerminology(query, system: ...)` and `validateFhirResource(resource)`.

---

## 4. Screen & Feature Inventory

### 4.1 Authentication & Onboarding
| File | Component | Key Behavior |
| --- | --- | --- |
| `features/auth/screens/auth_screen.dart` | `AuthScreen` | Segmented **Sign In / Sign Up** mode, email/password/name/phone/confirm-password validation, SSO buttons, consent checkbox, and **Continue as Guest** (`auth_guest_button`). Uses explicit `Key`s for automated testing (`auth_name_field`, `auth_email_field`, `auth_phone_field`, `auth_password_field`, `auth_confirm_password_field`, `auth_submit_button`, `auth_guest_button`). |
| `features/onboarding/onboarding_screen.dart` | `OnboardingScreen` | 3-step setup wizard (`initialStep` 0-indexed: Step 1 Care Region, Step 2 Elder Mode, Step 3 Wearables / Health ID / Upload Past Records). Launched at `initialStep: 0` from both Sign Up and the Profile modal. |

### 4.2 Primary Tabs & Modals
| Tab / Modal | File | Backend Calls | Notes |
| --- | --- | --- | --- |
| **Ask DrGodly** | `screens/ask_drgodly_screen.dart` | `POST /v1/chat/sessions/default/messages` | Renders `_ElderCallBanner` (when Elder Mode ON), `_HeroGreetingCard`, `_StateBusStrip`, keyed `_ChatBubble` list with embedded A2UI cards, quick prompt chips, attachment upload (`showUploadSourceSheet`), and browser voice input. Uses `ref.listen` on `pendingAskAiPrompt` to accept prompts handed off from Records Vault. |
| **Manager** | `screens/manager_screen.dart` | `GET /v1/manager/habits`, `POST /v1/manager/habits`, `POST /v1/manager/habits/{id}/toggle`, `POST /v1/manager/nutrition/meals`, `POST /v1/manager/nutrition/hydration` | 4 full-width `Expanded` pill tabs (`Reminders`, `Weight & Diet`, `Sleep Analysis`, `Family Care`) with `FittedBox` labels. `_SleepLegend` uses `Expanded` + `FittedBox` and Family Care grid uses `childAspectRatio: 1.15` to prevent overflows. |
| **Devices** | `screens/devices_screen.dart` | `GET /v1/devices`, `POST /v1/devices/{type}/pair`, `POST /v1/devices/sync` | Displays `HR / SpO2 / HRV` segmented `TelemetryAreaChart`, 8 device categories (6 connected by default), inline Pair/Sync buttons, and push navigation to `DeviceDetailSubscreen`. |
| **Care** | `screens/care_screen.dart` | `GET /v1/care/doctors`, `/hospitals`, `/pharmacy/refills`, `/coverage`; `POST /v1/care/consults`, `/pharmacy/refills/{id}/order` | Region switcher banner + 5 full-width `Expanded` pill tabs (`Records`, `Doctors`, `Hospitals`, `Pharmacy`, `Insurance`). Insurance `DropdownButtonFormField` sets `isExpanded: true` to prevent overflow. |
| **Video AI** | `screens/video_ai_screen.dart` | `POST /v1/video/sessions`, `/analyze`, `/save` | Fullscreen dark dialog with 3 modes (`Symptom Check`, `Review Meds`, `Lab Report`), conditional `LiveCameraView`, mute toggle, `Save to Record` (opens `FhirReviewSheet` in Lab mode), or `Save to Chat` (returns `VideoSnapshotResult` into Ask DrGodly). |
| **Profile Modal** | `widgets/drgodly_profile_modal.dart` | — | Prominent gradient shortcut to FHIR Vault, user/guest summary, region `ChoiceChip` selector, Elder Mode toggle, `Setup & Onboarding` (`initialStep: 0`), and `Sign Out` / `Sign In`. |

### 4.3 Subscreens (`lib/screens/subscreens/`)
- `care_detail_screens.dart` — Doctor booking, Hospital detail, and Pharmacy refill detail views.
- `device_detail_screens.dart` — `DeviceDetailSubscreen` (24-hour sensor stream, battery/firmware info, Connect/Disconnect toggle returning `bool` to parent).
- `family_detail_screens.dart` — `FeverTriageSubscreen` (calls `/v1/manager/family/fever-triage`), nutrition, immunization, and growth detail screens.
- `health_score_screen.dart` — Health readiness/score breakdown screen.
- `manager_detail_screens.dart` — `SleepDetailSubscreen`, habit streak, and coaching detail views.

### 4.4 Health Records Vault (`lib/features/health_records/`)
- `models/health_record_models.dart` (+ `.freezed.dart` / `.g.dart`): Immutable Freezed DTOs with JSON serialization and `toConfirmWritePayload()`.
- `services/record_picker_service.dart`: Cross-platform file/camera/gallery picker abstraction using `file_picker` & `image_picker` with mock fallback.
- `widgets/health_records_vault_view.dart`: Upload button, category filter chips, search bar, regional sync chips (`POST /v1/records/sync/{source}`), and record cards.
- `widgets/upload_source_sheet.dart`: Source picker sheet (PDF/File, Scan Paper, Photo Gallery) + multipart upload to `/v1/records/uploads`.
- `widgets/fhir_review_sheet.dart`: Human-in-the-loop (HITL) review sheet with editable biomarker fields (`Key('biomarker_value_${item.id}')`) before confirming FHIR commit.
- `widgets/record_detail_sheet.dart`: Record detail modal showing dynamic region-converted values and *"Ask AI About This Report"* handoff.

---

## 5. A2UI v1.0 Integration (`lib/a2ui/drgodly_a2ui_surfaces.dart`)

DrGodly renders agent-driven interactive cards across a trust boundary using Google's `a2ui_core` (`0.9.0`) and `a2ui_flutter` (`0.5.0`) with `BasicCatalog.v1_0Id`.

### 5.1 Built-in Surface Factories (`DrGodlyA2uiPayloads`)
| Factory | `surfaceId` | Action Event Name | Variant |
| --- | --- | --- | --- |
| `sleepRecoverySurface()` | `drgodly_sleep_recovery` | `open_sleep_tab` | `default` |
| `fhirConfirmSurface()` | `drgodly_fhir_confirm` | `confirm_fhir_save` | `primary` (`default` once saved) |
| `emergencySurface()` | `drgodly_emergency_escalate` | `call_emergency` | `primary` |

### 5.2 Idempotent Lifecycle (`DrGodlyA2uiSurfaceWidget`)
In `a2ui_core`, calling `createSurface` twice with the same `surfaceId` on the same `MessageProcessor` throws `INTEGRITY_ERROR`. `_DrGodlyA2uiSurfaceWidgetState` prevents this through four invariants:

1. **Signature Deduplication:** Computes `jsonEncode(rawMessages)` and skips processing entirely if identical to `_lastSignature`.
2. **Surface Creation Tracking:** Tracks `_createdSurfaceIds` (`Set<String>`). When updating an existing surface (e.g., `fhirSaved` flips `false → true` or emergency number changes `911 → 108`), `createSurface` entries for already-created IDs are stripped so only `updateComponents` runs.
3. **Delete Tracking & Error Isolation:** Removes IDs on `deleteSurface` and wraps `_processor.processMessages(filtered)` in `try/catch` with `debugPrint` so unexpected payloads never replace the chat screen with a grey `ErrorWidget`.
4. **Resource Cleanup:** Unsubscribes `_surfaceCreatedSub` and `_actionSub`, then calls `_processor.dispose()` inside `dispose()`.

---

## 6. Conditional Web / Native Modules (`lib/widgets/`)

Uses Dart conditional exports (`dart.library.html` / `web` package vs. stub) to keep Android/iOS/Desktop/Test builds compiling cleanly while unlocking browser APIs on Web:

- **Camera:** `web_camera_view.dart` → exports `web_camera_view_web.dart` on Web (`getUserMedia`) or `web_camera_view_stub.dart` elsewhere (renders fallback icon).
- **Voice Input:** `web_voice_input.dart` → exports `web_voice_input_web.dart` on Web (Web Speech API) or `web_voice_input_stub.dart` elsewhere (triggers `onError` callback which submits a sample voice query in prototype mode).
- **Charts:** `drgodly_charts.dart` provides `CustomPaint` visualizations (`SleepStackedBarChart`, `TelemetryAreaChart`).

---

## 7. Design Tokens & Elder Mode (`lib/theme/drgodly_theme.dart`)

| Token | Hex | Usage |
| --- | --- | --- |
| `DrGodlyColors.background` | `#F0F2F5` | App scaffold canvas |
| `DrGodlyColors.outerBackdrop` | `#E9ECEF` | Desktop frame surrounding backdrop (`>540px`) |
| `DrGodlyColors.card` | `#FFFFFF` | Card & header background (`borderRadius: 16`, `#E4E6EB` hairline) |
| `DrGodlyColors.accentBlue` / `skyBlue` | `#0866FF` | Primary CTAs, active tabs, brand gradient start |
| `DrGodlyColors.medicalTeal` | `#0D9488` | Brand gradient end, SpO2 chart accent |
| `DrGodlyColors.emerald` / `emeraldBg` / `emeraldText` | `#10B981` / `#E6F7F0` / `#057A55` | Safety Verified badges, Connected/Normal states |
| `DrGodlyColors.crimson` / `crimsonBg` | `#E41E3F` / `#FDE8EC` | Emergency CTA, End Call, Sign Out, Disconnect |
| `DrGodlyColors.sleepDeep` / `sleepRem` / `sleepLight` | `#4F46E5` / `#0EA5E9` / `#CED0D4` | Stacked sleep stage bar chart & HRV line |

**Elder Mode (`elderModeProvider == true`):**
- Applies `fontSizeFactor: 1.15` to `ThemeData.textTheme`.
- Displays the prominent `_ElderCallBanner` (*"Direct Video Health Call"*) at the top of `AskDrGodlyScreen`.
- Increases vertical padding on key onboarding action buttons (`14px → 16px`).
