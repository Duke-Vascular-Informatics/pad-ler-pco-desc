# pad-ler-pco-desc

Strategus/HADES **descriptive** study of patient-centered outcomes (PCO) after first lower
extremity revascularization (LER) **in chronic limb-threatening ischemia (CLTI)**, by index procedure type: open
(infrainguinal + suprainguinal), endovascular only, hybrid, and unspecified modality. IRB: Pro00119168. Private repo.

**PCO = patient-centered outcome** (not "perioperative complications"; clarified 2026-11-19). Population is CLTI
only (ischemic rest pain or tissue loss recorded 365 d before through the index day). The perioperative complications
built earlier (MI, stroke, HF, VTE, SSI, ...) are kept as clinician-centered comparators. The **primary outcome analysis** is competing-risk cumulative incidence with inverse-probability-of-censoring weights for loss to follow-up (`R/extract_cumulative_incidence.R`); the Strategus CohortIncidence tables are the cohort-based comparison. Outcomes are reported at 30 d, 90 d, 1 y, **3 y and 5 y**; the 3-/5-year results use their own cohorts
(ids +70 / +80) requiring that much follow-up, or death. The patient-centered
outcome taxonomy and the planned measurability assessment are in `docs/PCO_TAXONOMY.md` (draft, awaiting approval).

Converted from the `synthea-omop-template` scaffold on 2026-11-16; the legacy scaffold was retired
2026-11-16 (kept for reference under `archive/legacy_scaffold_2026-11-16/` and in git history).
Companion repos: [`pad-ler-pco-desc-report`](https://github.com/Duke-Vascular-Informatics/pad-ler-pco-desc-report)
(Word report, renders from `output/report_inputs/` only) and `../duke-prcc-deploy/studies/pad-ler-pco-desc`
(Duke PRCC bundle; untested on real PRCC as of 2026-11-17).

## Cohorts (`inst/Cohorts.csv`, circe JSON in `inst/cohorts/`, ids from the reserved local block)
| ids | Role |
|---|---|
| 9100301 | LER index (first open or endovascular LER, age >= 18, **no minimum prior observation**, and **>= 365 d follow-up OR death within 365 d**) |
| 9100302-9100305 | Partition of 9100301: open (OLER + SUPRA-OLER) / endovascular only / hybrid / unspecified modality (umbrella codes only) |
| 9100361-9100365 | EXCLUDED-patient counterparts of 9100301-5 (id + 60): the eligible first LERs removed because they were alive with < 365 d of observation. CohortGenerator only; described by `R/extract_excluded_followup.R` |
| 9100341-9100353 | "Outcome or death" composites (one per outcome except death; CohortIncidence only) used to count deaths WITHOUT each outcome |
| 9100310-9100323 | Outcomes: all-cause death, MI, stroke, heart failure, VTE, SSI, wound dehiscence, major/minor amputation, repeat LER, inpatient readmission, depression, chronic pain, impaired ambulation |

Outcomes are **new-onset** (added 2026-11-17): CohortIncidence `cleanWindow` removes a patient from an outcome's at-risk population if the outcome occurred before the index procedure - 365 days for acute events (MI, stroke, VTE, SSI, dehiscence, amputations), any recorded history for chronic conditions (heart failure, depression, chronic pain, impaired ambulation), none for death / repeat LER / readmission. The lookbacks are the `outcomeCleanWindow` table in `CreateStrategusAnalysisSpecification.R`; at-risk N therefore differs by outcome. This deviates from conventions s9 on purpose.

**Follow-up and mortality (added 2026-11-17):** every index cohort requires >= 365 days of observation after the index date OR death within 365 days (circe inclusion rule, validated against direct SQL on the synthetic CDM). Patients lost to follow-up alive before day 365 are excluded, so loss to follow-up inside the window is zero by construction and early deaths are kept. Death is a competing event: persons who died WITHOUT an outcome in a window = persons with (outcome or death) minus persons with the outcome (the composites share the outcome's clean window). This yields proportions, not Kaplan-Meier / cumulative-incidence estimates.

**Excluded patients:** their number, and their observed follow-up (bins, percentiles, and the split between *still under observation at the CDM data cut-off* and *lost before it*), are aggregated in SQL by `R/extract_excluded_followup.R` into `report_inputs/agg_excluded_followup_*.csv` (small cells suppressed with complementary suppression; no min/max; per-subgroup bins are not exported because they would be recoverable by subtraction).

**Who followed them up (added 2026-11-17):** `R/extract_vascular_followup.R` classifies each analyzed patient and each excluded-and-lost patient, from `visit_occurrence` after the index date (within 365 d and inside observation) and `provider.specialty_concept_id`, as: died within 365 d | vascular surgery visit (specialty 38004496, catalog `provider_specialty_vascular_surgery`) | visits but none vascular (*lost by the vascular team*) | visits but no provider specialty recorded | no documented visit (*lost by the system*). Aggregated in SQL with complementary suppression -> `agg_followup_vascular.csv`; report Supplemental Table S4. Care outside the CDM is invisible, and only that one specialty concept is counted. The synthetic CDM has a single provider specialty (General Practice), so it cannot produce vascular visits; the code path was tested by parameterising the specialty id and cross-checking counts against an independent patient-level query.

**Study period:** no calendar restriction. `R/extract_index_dates.R` is the one small aggregate query (first/last `cohort_start_date` per index cohort -> `report_inputs/agg_index_dates.csv`; one patient's procedure date, so egress review must approve it; NA below the small-cell threshold).

Concept sets are the authoritative `[DVI]` ATLAS sets (Rule 1, Tier 1b). Deferred legacy outcomes (not ported):
cardiovascular mortality, wound healing, functional-status decline, return to work, non-home discharge
(needs hand-authored SQL / discharge disposition), related vs unrelated readmission. Their original SQL is in
`archive/legacy_scaffold_2026-11-16/cohorts_sql/`.

## Pipeline
| Step | Command (dev container, repo root) | Output |
|---|---|---|
| 0 | `Rscript scripts/render_cohort_sql.R` (skips existing SQL; delete `inst/sql/sql_server/<id>.sql` to re-render) | `inst/sql/sql_server/*.sql` |
| 1 | `Rscript CreateStrategusAnalysisSpecification.R` | `inst/padLerPcoDescAnalysisSpecification.json` |
| 2 | `Rscript StrategusCodeToRun.R` (synthetic CDM `pad_ler_cdm_shared`) | `results/`, `output/report_inputs/` |
| 3 | `Rscript -e 'source("R/build_dashboard.R"); build_dashboard()'` (no database; reads `output/report_inputs/` or an approved export via `input_dir`) | `output/dashboard/pco_outcomes_dashboard.html` |

Modules: CohortGenerator, CohortDiagnostics, Characterization (Table 1 + time-to-event), CohortIncidence (30/90/365 d).
Read `strategus-study-template/docs/STRATEGUS_CONVENTIONS.md` before changing any module setting.
Real counts come only from the Duke PRCC run; synthetic counts are pipeline checks.

## Layout
`inst/` cohorts + spec | `CreateStrategusAnalysisSpecification.R` | `StrategusCodeToRun.R` | `R/extract_report_inputs.R`
(copies Strategus's suppressed CSVs for the report repo; no DB access) | `R/build_dashboard.R` + `inst/dashboard/dashboard_template.html`
(interactive offline HTML dashboard from the aggregate tables; no DB access) | `template_docs/` the retired scaffold's docs, for
reference only | `archive/` retired scaffold material.

## Interactive dashboard (added 2026-11-22)
**One-click refresh:** drop the PRCC archive in `../pad-ler-pco-desc-report/prcc_data/` (or `export_data/`) and run `scripts/update_dashboard.R` (VS Code: Run Source, or `Rscript scripts/update_dashboard.R`). It takes the newest archive by the timestamp in its file name, extracts it to `output/dashboard/export_<run>/`, rebuilds and opens the HTML. No database.

`build_dashboard()` turns `agg_cif.csv` (and, when present, `agg_cif_subgroups.csv`) into one self-contained HTML file: outcome
picker, index-type comparison with 95% bootstrap bands, estimator switch (IPCW / Aalen-Johansen / complete-case) and a
had-outcome / died-without / alive-without view per horizon. It reads only aggregate, suppressed CSVs and re-applies suppression.

**Subgroups:** `extract_cumulative_incidence(subgroups = TRUE)` (the default) also estimates every cell within age >= 65, female,
diabetes and dialysis-dependent ESRD (Table 1 definitions), crossed with index type, using the whole-population censoring weights.
Rows go to the new `agg_cif_subgroups.csv` (complementary suppression against the all-patient row); `agg_cif.csv` is unchanged
(verified identical on stubbed synthetic data). **The new file must be added to the egress review and synced to
`duke-prcc-deploy/studies/pad-ler-pco-desc` before the next PRCC run; not yet run on the synthetic CDM or PRCC.**
