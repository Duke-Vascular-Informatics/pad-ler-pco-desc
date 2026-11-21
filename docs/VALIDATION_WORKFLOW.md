# Phenotype validation workflow (pad-ler-pco-desc): plan and decisions

Status: **DRAFT**, written 2026-11-21. No PHI. Run instructions: `duke-prcc-deploy/pad-ler-pco-desc/review/README.md`. Modelled on `pad-oler-wound-char`
(`docs/ADJUDICATION_WORKFLOW.md`), simplified: there is no registry here, so the comparison is **OMOP versus the chart**.

## Decisions (2026-11-21)
| # | Decision |
|---|---|
| 1 | The review database is a **new module (`pco_`) in the existing wound-char REDCap project**; patients keep one record id across studies (shared `redcap_record_id_map.csv`). |
| 2 | **Tier A phenotypes first:** CLTI at the index operation, first LER, index procedure type (open / endovascular / hybrid), major amputation within 1 year (incl. limb and level), repeat revascularization within 1 year (incl. limb and planned versus unplanned). Chronic pain, impaired ambulation and non-home discharge are not in the first form. |
| 3 | **Split 10% development / 10% validation / 80% analysis-only**, assigned once. A **random sample inside each 10%** is reviewed (development 40, validation 100 by default, stratified by index type, floor 8 per type). The analysis still uses every patient. |
| 4 | Patient-level files are written only to `patient_level_data/` and are kept separate from the aggregate export; only the final suppressed validation table is exported. |

## Why these phenotypes, and what each review answers
The review is targeted at definitions that are custom-built or can silently select the wrong patients:
* **CLTI** removed 46% of first LERs. The sample of included patients gives the PPV of the rule. (Missed CLTI among excluded patients, a sensitivity question, needs a separate pool of
  excluded patients; it is not in this first form.)
* **Index type and first LER:** hybrid and unspecified modality come from code logic; "first" means first recorded in the data.
* **Major amputation and repeat revascularization:** the codes carry no laterality, so an event on the other limb is counted; planned staged procedures and minor amputations can be miscounted.

## Sample size (95% Wilson interval half-widths, expected PPV 0.90)
n=30: about ±11 points; n=50: ±8; n=100: ±6. Validation by type is wider (hybrid and unspecified are small). Sensitivity from a random sample is estimable but wide; report PPV as the main figure.

## The rules (the same as wound-char)
1. The development pool may be seen by the reviewers and shapes the definitions; its statistics steer the work and are not performance estimates.
2. The validation pool is withheld by the code from every import and table until `final_stage1.sh`, and scored once by `final_stage2.sh`. Anything changed after seeing validation results means a new validation pool.
3. Phenotype changes are made by principle (concept sets, windows, codes), tied to a clinical gap, and logged for every round, including changes that did not help.
4. Phenotypes are never tuned on outcome rates from the analysis tables.

## Open decisions to fill in before the first upload
- [ ] **Stopping rule** (suggested, as in wound-char): stop a variable's loop when a full round changes neither PPV nor agreement by more than ___ points, or the remaining disagreements are not phenotype problems (chart insufficient, clinical judgment), or ___ rounds have been run.
- [ ] **Adjudication guide:** CLTI standard (Rutherford 4 to 6; tissue loss versus rest pain), "first LER" (any earlier lower extremity revascularization anywhere documented), same-limb rule, definition of major amputation (above the ankle), planned versus unplanned.
- [ ] Single reviewer per chart or a second reviewer on a subset (suggested: second review of about 20 charts to report agreement).
- [ ] Pinned CDM snapshot for the development phase (a new load changes OMOP values for reasons unrelated to the phenotype).
- [ ] IRB / Honest Broker confirmation that chart review of these patients is covered by Pro00119168 and that REDCap is approved for PHI.

## Known limits
* A disagreement-only review cannot estimate sensitivity; here the pools are random, so sensitivity is estimable but imprecise.
* The validation table suppresses any count that is, or whose complement is, 1 to 4. A PPV of 48/49 is therefore not shown; ask the Honest Broker before relaxing this.
* The development statistics use the REDCap values recomputed under the **current** definitions, so they change when a definition changes, which is the point of the loop.
