# 05 · Data Models, FHIR R4 Mapping & Clinical Rules

Canonical cross-layer reference linking Flutter models, FastAPI Pydantic schemas, SQLAlchemy ORM tables, FHIR R4 resources, terminology code systems, unit conversions, and deterministic clinical rules.

---

## 1. Cross-Layer Entity Mapping

| Domain Concept | Flutter Model (`app/lib/`) | Backend Pydantic / Route | DB Table (`server/app/db.py`) | FHIR R4 Resource |
| --- | --- | --- | --- | --- |
| **User / Session** | `AuthUser`, `AuthState` | `SignInRequest`, `SignUpRequest`, `AuthUserResponse` | Managed by `bezs-iam` | `Patient` (`patients/me`) |
| **Family / Child Link** | Static Mia profile (`manager_screen.dart`) | `FamilyMemberRequest` (`/v1/auth/family`) | `family_links` | `Patient` / `RelatedPerson` (future) |
| **Health Record Container** | `HealthRecord` (Freezed) | `ConfirmDraftRequest` (`/v1/records/drafts/{id}/confirm`) | `vault_records` (`payload` JSON) | `DocumentReference` + `Provenance` |
| **Lab Biomarker / Vital** | `ExtractedBiomarker` (Freezed) | `ExtractedItemInput`, `WearableRollupRequest` | Inside `vault_records.payload` | `Observation` (`laboratory` / `vital-signs`) |
| **Prescription / Med** | `ExtractedBiomarker` (`RxNorm`), `PharmacyRefill` | `ExtractedItemInput`, `RefillOrderRequest` | Inside `vault_records.payload` | `MedicationStatement` / `MedicationRequest` |
| **Immunization** | `ExtractedBiomarker` (`CVX`) | `ExtractedItemInput`, `GET /clinical/immunizations/schedule` | Inside `vault_records.payload` | `Immunization` |
| **Diagnosis / Problem** | `ExtractedBiomarker` (`ICD-10`) | `ExtractedItemInput` | Inside `vault_records.payload` | `Condition` |
| **Habit Reminder** | `HabitReminder` | `HabitCreateRequest` (`/v1/manager/habits`) | `habits` | App engagement plane (non-FHIR) |
| **Meal Entry** | `MealLogEntry` | `MealCreateRequest` (`/v1/manager/nutrition/meals`) | `meals` | App engagement plane (non-FHIR) |
| **Hydration Log** | `_hydrationMl` (`int`) | `HydrationAddRequest` (`/v1/manager/nutrition/hydration`) | `hydration_logs` | App engagement plane (non-FHIR) |
| **Wearable Device** | `WearableDevice` | `GET /v1/devices`, `POST /v1/devices/{type}/pair` | — | `Device` (read from `fhir-server`) |
| **Doctor / Consult** | `DoctorProfile` | `ConsultBookingRequest` (`/v1/care/consults`) | — | `PractitionerRole`, `Appointment` |
| **Hospital** | `HospitalInfo` | `GET /v1/care/hospitals` | — | `Location` (`_include=Location:organization`) |
| **Insurance Coverage** | Region scheme label | `GET /v1/care/coverage` | — | `Coverage` |
| **Push Notification Token** | — | `PushTokenRequest` (`/v1/clinical/notifications/register`) | `device_push_tokens` | App plane (non-FHIR) |

---

## 2. Terminology Code System URIs

Defined in `server/app/routers/records.py` (`CODE_SYSTEM_URIS`):

| Short Name (`codeSystem`) | Canonical FHIR System URI | Primary Resource |
| --- | --- | --- |
| `LOINC` | `http://loinc.org` | `Observation` |
| `RxNorm` | `http://www.nlm.nih.gov/research/umls/rxnorm` | `MedicationStatement` |
| `CVX` | `http://hl7.org/fhir/sid/cvx` | `Immunization` |
| `ICD-10` / `ICD-10-CM` | `http://hl7.org/fhir/sid/icd-10-cm` | `Condition` |
| `SNOMED` | `http://snomed.info/sct` | Terminology / clinical coding |
| Units (`valueQuantity.system`) | `http://unitsofmeasure.org` | `Observation.valueQuantity` |
| Interpretation | `http://terminology.hl7.org/CodeSystem/v3-ObservationInterpretation` | `Observation.interpretation` (`H`, `L`, `N`) |
| Record Category | `https://drgodly.example/CodeSystem/record-category` | `DocumentReference.category` |
| Provenance Activity | `http://terminology.hl7.org/CodeSystem/v3-DataOperation` | `Provenance.activity` (`CREATE`) |

### Key Coded Observations Used in Codebase

| Code | System | Display | Source |
| --- | --- | --- | --- |
| `2093-3` | LOINC | Total Cholesterol | Seeded Lipid Panel (`health_records_provider.dart`) |
| `13457-7` | LOINC | LDL-C (Calculated) | Seeded Lipid Panel & Backend OCR draft |
| `2089-1` | LOINC | LDL Cholesterol | Sample upload draft (`createSampleDraft`) |
| `2085-9` | LOINC | HDL Cholesterol | Seeded Lipid Panel & OCR drafts |
| `2571-8` | LOINC | Triglycerides | Seeded Lipid Panel |
| `43396-1` | LOINC | Non-HDL Cholesterol | Seeded Lipid Panel |
| `13458-5` | LOINC | VLDL Cholesterol | Seeded Lipid Panel |
| `4548-4` | LOINC | Hemoglobin A1c (HbA1c) | Seeded HbA1c, OCR draft & EMR sync adapter |
| `27353-2` | LOINC | Estimated Avg Glucose | Seeded HbA1c record |
| `1558-6` | LOINC | Fasting Glucose | Sample upload draft |
| `85354-9` | LOINC | Resting Blood Pressure | Seeded Discharge Summary |
| `8867-4` | LOINC | 7-day Resting Heart Rate Mean (`/min`) | `WearableRollupAgent` |
| `59408-5` | LOINC | Nocturnal SpO2 Nadir (`%`) | `WearableRollupAgent` |
| `617314` | RxNorm | Atorvastatin Calcium 10 mg | Seeded Prescription |
| `316672` | RxNorm | Cholecalciferol (Vitamin D3) 2000 IU | Seeded Prescription |
| `158` | CVX | Influenza Quadrivalent | Seeded Vaccine & Regional Schedules |
| `115` | CVX | Tdap Booster | Seeded Vaccine & Regional Schedules |
| `20` | CVX | DTaP / 4-in-1 Pre-school Booster | US / UK Immunization Schedules |
| `10` | CVX | IPV / Polio Booster | IN Immunization Schedule |
| `114` | CVX | Meningococcal (MenACWY) | MENA Immunization Schedule |
| `E78.5` | ICD-10 | Mild Dyslipidemia (Controlled) | Seeded Discharge Summary |

---

## 3. Clinical Unit Conversions (`RegionConfig`)

Implemented in `app/lib/providers/app_providers.dart`. Canonical baselines are stored in `mg/dL` (`ExtractedBiomarker.mgDlBaseline`) and formatted dynamically when `usesMmolL == true` (`UK`, `EU`, `MENA`):

| Analyte (`conversionKind`) | Formula (`mg/dL` → `mmol/L`) | Rounding | Example (`mg/dL` → `mmol/L`) |
| --- | --- | --- | --- |
| `cholesterol` | `mgDl * 0.02586` | 2 decimals | `112` → `2.90 mmol/L` |
| `triglyceride` | `mgDl * 0.01129` | 2 decimals | `114` → `1.29 mmol/L` |
| `glucose` | `mgDl * 0.0555` | 1 decimal | `96` → `5.3 mmol/L` |

When `usesMmolL == false` (`US`, `IN`), values render as rounded integers in `mg/dL`.

---

## 4. HealthRecord FHIR Confirm-Write Payload

Notice a minor contract naming difference between Flutter's preview payload builder (`HealthRecord.toConfirmWritePayload()`) and the live BFF endpoint (`POST /v1/records/drafts/{draftId}/confirm`):
- `HealthRecord.toConfirmWritePayload()` builds a client-side FHIR transaction `Bundle` (`resourceType: "Bundle"`, `type: "transaction"`, matching `lastConfirmWritePayload` tested in `health_records_test.dart`).
- `HealthRecordsNotifier.confirmAndSaveDraft()` actually posts `ConfirmDraftRequest` JSON (`draftId`, `documentTitle`, `documentType`, `reportDate`, `facilityName`, `sourceLabel`, `fileName`, `patientId`, `items[]`) to `/v1/records/drafts/{draftId}/confirm`, and the **server** performs the authoritative translation to FHIR R4 resources + `Provenance`.

---

## 5. Deterministic Clinical Rules & Safety Tables

All dosing, interaction, growth, and emergency rules are **100% deterministic Python logic** — never generated by an LLM.

### 5.1 Pediatric Fever Triage (`POST /v1/manager/family/fever-triage`)
- **Paracetamol (Acetaminophen):** `round(weightKg * 15.0)` mg — *"Every 4–6 hours as needed (max 4 doses / 24h)"*
- **Ibuprofen:** `round(weightKg * 10.0)` mg if `ageMonths >= 6`, else `null` (*"Not recommended under 6 months"*)
- **High Fever Alert:** `highFeverAlert = (temperatureC >= 39.0)`
- **Static Red Flags:** Difficulty/fast breathing, non-blanching rash or stiff neck, inconsolable crying/lethargy/seizures, no wet diapers/tears for 8+ hours.

### 5.2 Drug-Drug Interaction Table (`POST /v1/clinical/ddi-check`)
Defined in `server/app/routers/clinical.py` (`KNOWN_INTERACTIONS`), performing pairwise case-insensitive substring matching:

| Drug Pair | Severity | Clinical Note |
| --- | --- | --- |
| `atorvastatin` + `clarithromycin` | `major` | Clarithromycin increases atorvastatin levels; risk of myopathy. |
| `atorvastatin` + `gemfibrozil` | `major` | Concurrent use increases rhabdomyolysis risk. |
| `warfarin` + `ibuprofen` | `major` | NSAIDs increase GI bleeding risk with warfarin. |
| `metformin` + `contrast` | `moderate` | Hold metformin around iodinated contrast procedures. |
| `vitamin d3` + `atorvastatin` | `none` | Excluded from `interactions[]` (`hasInteractions: false`). |

### 5.3 Approximate Pediatric Growth Percentile (`POST /v1/clinical/growth-percentile`)
```python
expected_kg = 8.0 + (ageMonths * 0.18)
ratio = weightKg / max(expected_kg, 1.0)
percentile = max(5, min(95, round(50 * ratio)))
# status: "Within healthy WHO/CDC range" if 10 <= percentile <= 90 else "Follow up with pediatrician"
```
> **Disclaimer:** Placeholder linear approximation for prototype demonstration — replace with official WHO/CDC LMS z-score tables before clinical use.

### 5.4 Regional Immunization Schedules (`GET /v1/clinical/immunizations/schedule`)

| Region | CVX | Vaccine | Status | Window |
| --- | --- | --- | --- | --- |
| `US` | `158` | Influenza (Quadrivalent) | `due` | Annual |
| `US` | `115` | Tdap | `completed` | Every 10 years |
| `US` | `20` | DTaP (Pediatric) | `scheduled` | 4–6 years |
| `IN` | `158` | Influenza (Quadrivalent) | `due` | Annual (IAP) |
| `IN` | `115` | Tdap / Td | `completed` | Booster |
| `IN` | `10` | IPV / Polio Booster | `scheduled` | 4–5 years (UIP/IAP) |
| `UK` | `158` | Seasonal Flu (NHS) | `due` | Annual |
| `UK` | `20` | 4-in-1 Pre-school Booster | `scheduled` | 3y 4m (NHS) |
| `EU` | `158` | Seasonal Influenza | `due` | Annual |
| `EU` | `115` | Tdap Booster | `completed` | 10-year booster |
| `MENA` | `158` | Seasonal Influenza | `due` | Annual (MoH/DHA) |
| `MENA` | `115` | Tdap Booster | `completed` | Every 10 years |
| `MENA` | `114` | Meningococcal (MenACWY) | `scheduled` | Travel / Hajj & Umrah |
