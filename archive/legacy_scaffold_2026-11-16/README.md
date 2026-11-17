# Retired synthea-omop-template scaffold (reference only)

Kept so nothing needed for the deferred outcomes is lost; all of it is also in git history before 2026-11-16.

- `cohorts_sql/` - the legacy hand-written cohort SQL, including the outcomes NOT yet ported to circe
  (cardiovascular mortality, wound healing, functional status, return to work, non-home discharge,
  related/unrelated readmission). Their concept IDs were NOT `[vocab query]`-verified; re-verify (Rule 1) before
  porting. Triage each against the template's `CIRCE_ESCAPE_HATCH.md` first.
- `study_params.yaml` - the legacy outcome/target parameters (the placeholder target concept ids were never filled).
- `covariates/` - legacy covariate lists.

Nothing here is executed by the current pipeline.
