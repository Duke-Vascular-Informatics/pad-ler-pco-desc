# Final descriptive analysis plan: pad-ler-pco-desc

IRB Pro00119168. This plan fixes the analysis so that the analysis does not change when we refine the phenotypes; only the phenotype definitions (and the version stamped on the report) change. `VALIDATION_WORKFLOW.md` describes phenotype validation.

## Population
First recorded lower extremity revascularization (LER), age >= 18, with chronic limb-threatening ischemia (CLTI: coded ischemic rest pain or tissue loss, 365 days before through the index date), no minimum prior observation. Index types: open (incl. suprainguinal), endovascular, hybrid, unspecified modality. The report states eligibility for each horizon (follow-up rule; administrative restriction to patients indexed at least one horizon before the CDM's end).

## Estimands and estimators (fixed)
| Question | Reported as | Method |
|---|---|---|
| Perioperative complications (MI, stroke, heart failure, VTE, SSI, wound dehiscence) | 30 d only | IPCW competing-risk cumulative incidence |
| Length of stay, non-home discharge | index hospitalization | aggregate in SQL |
| Major amputation, minor amputation, chronic pain, impaired ambulation, depression, repeat LER, readmission | 30 d, 90 d, 1 y, 3 y, 5 y | IPCW competing-risk cumulative incidence |
| Death | 30 d to 5 y | death table; complete capture assumed to the data-driven coverage date; not weighted |
Death is a competing event, never weighted. Comparison estimators: covariate-free Aalen-Johansen and the cohort-based complete-case design. Percentile bootstrap CIs. We suppress cells under the minimum count using complementary suppression. Table 1 follows pad-amp-nhd-val plus diabetes, ESRD, CAD.
We do not tune the analysis on outcome rates, and never on synthetic-data results.

## IPCW weighting (loss to follow-up): specification
- **Censoring** = observation period ends before the horizon with no death recorded within `death_grace_days` (default 182 d, 6 months) of the observation end. We count a death recorded within 6 months after the last follow-up (end of the observation period) as an observed competing death ("died without the outcome"), not as loss to follow-up, ASSUMING no unrecorded outcome in that gap (study-team decision 2026-12-01; `death_grace_days = 0` restores the earlier rule; the value is in `agg_cif_settings.csv`). Deaths later than 6 months after observation ends, or after the horizon, still leave the patient censored. Death is the competing event and we never weight it; mortality assumes complete death capture to the data-driven coverage date and has weight 1.
- **Model**: one Cox proportional-hazards model for time to censoring per horizon (7 d to 5 y) and censoring definition, fitted on that horizon's population (patients indexed at least one horizon before the CDM end).
- **Predictors**: age at index / 10; index year - 2000; log(1 + days of prior observation); log(1 + visits in the 365 d before index); log(1 + condition records in the 365 d before index); sex, race and index procedure type (each only if it has >= 2 levels in that population). Not included: comorbidities (diabetes, ESRD, CAD), CLTI severity, care site, vascular follow-up, subgroup variables.
- **Weights**: 1 / P(still observed at the event or horizon time), baseline hazard centered at the covariate means, linear predictor clamped to +/-20, weights truncated at the 99th percentile. Fallback: Kaplan-Meier censoring curve (no covariates) if the Cox fit fails or there are < 10 losses or < 50 patients.
- **Subgroups** (age >= 65, female, diabetes, ESRD): we reuse the whole-population weights; no subgroup-specific model.
- **Diagnostics**: `agg_cif_diagnostics.csv` (model used, patients lost, weight median / p99 / max, effective sample size) and the report's censoring-diagnostics supplement. Weights remove bias only to the extent loss to follow-up is explained by the predictors above. Implementation: `R/extract_cumulative_incidence.R`, `fit_censoring`.

## Phenotypes are versioned inputs
`inst/phenotype_status.yaml` holds `phenotype_version` and each phenotype group's validation status. At extraction `R/phenotype_manifest.R` fingerprints every `inst/cohorts/*.json`; the export carries `agg_phenotype_manifest.csv`, `agg_phenotype_status.csv` and the version/fingerprint in `_report_config.yaml`. The report adds Supplemental Table "Phenotype Definitions and Validation Status" and a limitation paragraph; chart-review PPV/sensitivity appear automatically when `agg_pco_validation.csv` is in the export. Current version: **P0** (unvalidated).

## Updating a phenotype (after a validation round)
1. Review misclassified cases (`final_stage2` output, patient-level, never exported) and decide the change from the **development** 10% only.
2. Edit the cohort JSON (or its concept set); `Rscript scripts/render_cohort_sql.R` after deleting the stale SQL; rerun `CreateStrategusAnalysisSpecification.R`.
3. Bump `phenotype_version` (P0 -> P1), set the affected groups to `in_development`, and write what changed in `version_note`.
4. Sync `inst/` and `R/` to `duke-prcc-deploy/pad-ler-pco-desc`, rerun on PRCC, re-export; the new fingerprint appears in the report.
5. Score the frozen version on the **validation** 10% once (`final_stage1/2`); set the groups to `validated`, set `validation_round`, and rerun the extract. The report then shows the predictive values. A definition changed after scoring is `in_development` again and the report does not show its old result for the new version.
6. We never review the 80% holdout.

## What the report says until validation is complete
All phenotype-based rates are estimates of coded events; misclassification is unquantified (stated as a limitation and per group in the supplement).

## Major amputation as a second competing event for repeat revascularization (study-team decision 2026-12-01)
For repeat LER (9100319) a recorded major amputation (9100317) before the repeat procedure removes the limb from risk, so the amputation is a competing event
next to death. The extract (`ampId`, `ampCompeteIds`; set `ampCompeteIds = integer(0)` to switch off) reports four mutually exclusive shares at each
horizon: repeat LER, major amputation without it, death without either, and neither (F1 + F3 + F2 + F0 = 1). First event wins; ties resolve
outcome, then amputation, then death. Only amputations recorded during observation count. IPCW, Aalen-Johansen and the complete-case cohort estimator
all handle the amputation competing event; bootstrap CIs and complementary suppression cover the new cell. New `agg_cif.csv` / `agg_cif_subgroups.csv` columns:
`events_amputation_observed`, `cif_amputation_without_outcome` (+ `_lcl`, `_ucl`), NA for every other outcome. Other outcomes are unchanged.

