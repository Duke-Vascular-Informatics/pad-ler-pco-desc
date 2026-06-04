-- =============================================================================
-- cohorts/outcome_non_home_discharge.sql
-- OUTCOME COHORT — Non-home Discharge (SNF / Rehab / LTAC) (Tier 2)
--
-- CLINICAL RATIONALE:
--   Discharge to skilled nursing facility (SNF), inpatient rehabilitation,
--   or long-term acute care (LTAC) after lower extremity revascularization.
--   Suckow et al. (JVS): CLTI patients prioritize mobility and independence
--   above pain, wounds, and mental health — discharge destination is a direct
--   proxy for functional outcome. Khan et al. (JVS): ambulatory status is an
--   adjunct decision-making tool post-WIfI assessment for CLTI patients.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID (additional_outcomes.cohort_id)
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      discharge_to_concept_id values for SNF/Rehab/LTAC
--                             NOTE: unlike other outcomes, these are DISCHARGE
--                             DESTINATION concept IDs (not clinical condition or
--                             procedure concept IDs). Set in study_params.yaml
--                             additional_outcomes for "non_home_discharge".
--
-- COHORT LOGIC:
--   All inpatient visits with a non-home discharge destination in the study window.
--   cohort_start_date = visit_start_date (index admission date).
--   The post-index filter is applied in Step 8.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_non_home_discharge.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"non_home_discharge" in study_params.yaml to discharge_to_concept_id values '
    'for SNF, inpatient rehab, and LTAC. '
    'Use: Rscript scripts/concept_lookup.R "skilled nursing facility" Observation',
    16, 1
  );
  RETURN;
}

DELETE FROM @target_database_schema.@target_cohort_table
WHERE cohort_definition_id = @outcome_cohort_id;

INSERT INTO @target_database_schema.@target_cohort_table (
  cohort_definition_id,
  subject_id,
  cohort_start_date,
  cohort_end_date
)
SELECT
  @outcome_cohort_id                                    AS cohort_definition_id,
  vo.person_id                                          AS subject_id,
  CAST(vo.visit_start_date AS DATE)                    AS cohort_start_date,
  ISNULL(
    CAST(vo.visit_end_date AS DATE),
    DATEADD(DAY, 1, CAST(vo.visit_start_date AS DATE))
  )                                                     AS cohort_end_date
FROM @cdm_database_schema.visit_occurrence vo
WHERE
  -- Filter to inpatient visits with non-home discharge disposition.
  -- @outcome_concept_ids = discharge_to_concept_id values for SNF/Rehab/LTAC.
  -- Verify these concept IDs with: Rscript scripts/concept_lookup.R "skilled nursing"
  vo.visit_concept_id = 9201   -- Inpatient Visit
  AND vo.discharge_to_concept_id IN (@outcome_concept_ids)
  AND vo.visit_start_date >= CAST('@study_start_date' AS DATE)
  AND vo.visit_start_date <= CAST('@study_end_date'   AS DATE);
