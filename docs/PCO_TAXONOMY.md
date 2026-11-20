# Patient-centered outcome (PCO) taxonomy — DRAFT for study-team approval

**Status: draft, no concept IDs asserted.** Every row below says what a patient-centered outcome could look like in
OMOP and what is already built. Per Rule 1 (CLAUDE.md) no concept ID enters a cohort or script until it has been
through the three lookup tiers and labelled `[vocab query]`. "PCO" in this study = **patient-centered outcome**
(clarified 2026-11-19; earlier work read it as "perioperative complications").

Sources:
- Johnson AP. ABMS Scholars proposal, *Empowering Clinicians to Evaluate Local Patient-Centered Outcomes in CLTI Using
  EHR Data* — Aim 2: map outcomes to OMOP, assess completeness, consistency and temporal resolution; classify each as
  **reliably captured / inconsistently captured / absent**; named outcomes: pain, mobility, wound healing, independence,
  quality of life, over short, intermediate and long horizons.
- Goodney P, et al. A systematic review of patient-reported outcome measures in patients with chronic limb-threatening
  ischemia. J Vasc Surg 2022;75:1762-75. Central PROM domains (Fig 2): **pain, wound, mobility, social impact, mental
  health**. PROMs in use: VascuQoL, WIQ, Peripheral Artery Questionnaire, PADQOL, NeuroQoL, Wound-QoL, EQ-5D, SF-6/8/12/36.

## Study population
CLTI only (decided 2026-11-19): first LER, age >= 18, with ischemic rest pain or ischemic tissue loss recorded from
365 d before through the index day (local catalog sets `pad_indication_rest_pain` + `pad_indication_tissue_loss`),
>= 365 d follow-up or death within 365 d, no minimum prior observation.

## Deliverables (decided 2026-11-19)
1. **Measurability** (grant Aim 2): per PCO, among CLTI patients: % with >= 1 record per horizon (completeness), records
   per patient, % with a baseline AND a follow-up value (can change be measured?), median days between records
   (temporal resolution), source table(s). Class thresholds for reliably / inconsistently / absent: **TO DECIDE**.
2. **Incidence / status** by LER type, as for the existing outcomes (30 / 90 / 365 d; competing mortality).
3. The existing complication outcomes stay as separately labelled **clinician-centered comparators**.

## Taxonomy
Horizons: 30 d, 90 d, 365 d, **3 y (1095 d) and 5 y (1825 d)** (added 2026-11-19; the 3- and 5-year horizons use their own cohorts 9100371-375 / 9100381-385 that require that much follow-up, or death).
"Built" = a cohort already exists in `inst/cohorts/`.

| Domain | PCO | Candidate OMOP representation | Built | Concept work |
|---|---|---|---|---|
| Pain | Chronic / persistent pain | condition_occurrence (pain dx) | 9100322 chronic pain | verified in catalog |
| Pain | Pain intensity (NRS/VAS) | measurement (LOINC pain score) | no | vocab query |
| Pain | Rest pain after revascularization | condition_occurrence | no (CLTI entry rule uses it at baseline) | catalog `pad_indication_rest_pain` |
| Pain | Analgesic burden (opioid exposure) | drug_exposure / drug_era | no | vocab query; drug_era absent on PRCC |
| Wound | Persistent / new ischemic ulcer or gangrene after index | condition_occurrence | no | catalog `pad_indication_tissue_loss` |
| Wound | Wound care (debridement, dressing, wound clinic visit) | procedure_occurrence, visit care site | no | vocab query |
| Wound | Wound infection / osteomyelitis | condition_occurrence | 9100315 SSI, 9100316 dehiscence (partial) | vocab query |
| Wound | Wound healing | no direct code; proxy = no tissue-loss code after day X | no | design decision |
| Mobility | Impaired ambulation | observation / condition | 9100323 | verified |
| Mobility | Mobility aids, prosthesis, wheelchair | device_exposure / procedure | no | vocab query |
| Mobility | PT / OT / rehab | procedure_occurrence, visit | no | vocab query |
| Mobility | Walking tests (6MWT, WIQ) | measurement | no | vocab query |
| Independence / social | Non-home discharge, SNF / home health | visit_occurrence.discharged_to_concept_id | deferred | check source |
| Independence / social | Return to work, living situation | observation | deferred | probably absent |
| Mental health | Depression | condition_occurrence | 9100321 | verified |
| Mental health | Depression/anxiety screens (PHQ-9, GAD-7) | measurement | no | vocab query |
| Quality of life | PROMs (EQ-5D, SF-12/36, VascuQoL, WIQ, PADQOL) | measurement / observation | no | vocab query; VascuQoL/WIQ may have no standard concept |
| Limb outcomes | Major / minor amputation, repeat LER, amputation-free survival | procedure_occurrence, death | 9100317-319 | verified |
| Survival | All-cause mortality | death | 9100310 | built |
| Treatment burden | Inpatient readmission, ED visits | visit_occurrence | 9100320 readmission | ED visits not built |

## First-run scope (decided 2026-11-19)
Rows judged most likely to be well populated: **treatment burden, survival, limb outcomes, mobility**. **Wound healing is on
hold.** Pain, mental health, independence/social and QoL/PROM rows are not in the first run (they can still be added to the
measurability assessment later as likely "absent" findings).

| In first run | Rows |
|---|---|
| Survival | all-cause mortality (built 9100310) |
| Limb outcomes | major / minor amputation, repeat LER (built 9100317-319); amputation-free survival (to build: major amputation or death) |
| Treatment burden | inpatient readmission (built 9100320); ED visits (to build, needs vocab query) |
| Mobility | impaired ambulation (built 9100323); mobility aids / prosthesis, PT / OT / rehab (to build, need Rule 1 lookups) |
| On hold | wound healing; and all other rows until requested |

## Open decisions
1. ~~Which rows are in the first PRCC run~~: DECIDED, see First-run scope.
2. Thresholds for reliably / inconsistently / absent (e.g. >= 50% / 10-50% / < 10% of CLTI patients with a record).
3. ~~Wound healing~~: ON HOLD.
4. ~~Which long horizon to add~~: DONE, 3 and 5 years.
5. LLM extraction arm (grant Aim 3) is out of scope for this repo; the measurability output decides what to extract.
