# Final descriptive analysis plan: pad-ler-pco-desc

IRB Pro00119168. This plan fixes the analysis so it does not change when phenotypes are refined; only the phenotype definitions (and the version stamped on the report) change. Phenotype validation is described in `VALIDATION_WORKFLOW.md`.

## Population
First recorded lower extremity revascularization (LER), age >= 18, with chronic limb-threatening ischemia (CLTI: coded ischemic rest pain or tissue loss, 365 days before through the index date), no minimum prior observation. Index types: open (incl. suprainguinal), endovascular, hybrid, unspecified modality. Eligibility for each horizon is stated in the report (follow-up rule; administrative restriction to patients indexed at least one horizon before the CDM's end).

## Estimands and estimators (fixed)
| Question | Reported as | Method |
|---|---|---|
| Perioperative complications (MI, stroke, heart failure, VTE, SSI, wound dehiscence) | 30 d only | IPCW competing-risk cumulative incidence |
| Length of stay, non-home discharge | index hospitalization | aggregate in SQL |
| Major amputation, minor amputation, chronic pain, impaired ambulation, depression, repeat LER, readmission | 30 d, 90 d, 1 y, 3 y, 5 y | IPCW competing-risk cumulative incidence |
| Death | 30 d to 5 y | death table; complete capture assumed to the data-driven coverage date; not weighted |
Death is a competing event, never weighted. Comparison estimators: covariate-free Aalen-Johansen and the cohort-based complete-case design. Percentile bootstrap CIs. Cells under the minimum count are suppressed with complementary suppression. Table 1 follows pad-amp-nhd-val plus diabetes, ESRD, CAD.
Not tuned on outcome rates, and never on synthetic-data results.

## Phenotypes are versioned inputs
`inst/phenotype_status.yaml` holds `phenotype_version` and each phenotype group's validation status. At extraction `R/phenotype_manifest.R` fingerprints every `inst/cohorts/*.json`; the export carries `agg_phenotype_manifest.csv`, `agg_phenotype_status.csv` and the version/fingerprint in `_report_config.yaml`. The report adds Supplemental Table "Phenotype Definitions and Validation Status" and a limitation paragraph; chart-review PPV/sensitivity appear automatically when `agg_pco_validation.csv` is in the export. Current version: **P0** (unvalidated).

## Updating a phenotype (after a validation round)
1. Review misclassified cases (`final_stage2` output, patient-level, never exported) and decide the change from the **development** 10% only.
2. Edit the cohort JSON (or its concept set); `Rscript scripts/render_cohort_sql.R` after deleting the stale SQL; rerun `CreateStrategusAnalysisSpecification.R`.
3. Bump `phenotype_version` (P0 -> P1), set the affected groups to `in_development`, and write what changed in `version_note`.
4. Sync `inst/` and `R/` to `duke-prcc-deploy/pad-ler-pco-desc`, rerun on PRCC, re-export; the new fingerprint appears in the report.
5. Score the frozen version on the **validation** 10% once (`final_stage1/2`); set the groups to `validated`, set `validation_round`, and rerun the extract. The report then shows the predictive values. A definition changed after scoring is `in_development` again and its old result is not shown for the new version.
6. The 80% holdout is never reviewed.

## What the report says until validation is complete
All phenotype-based rates are estimates of coded events; misclassification is unquantified (stated as a limitation and per group in the supplement).
