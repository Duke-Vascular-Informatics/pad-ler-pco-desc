-- =============================================================================
-- cohorts/outcome_mortality.sql
-- OUTCOME COHORT — All-cause Mortality (Tier 1)
--
-- CLINICAL RATIONALE:
--   All-cause death after lower extremity revascularization. Primary component
--   of amputation-free survival (AFS) across all major CLTI trials. The BASIL
--   model best predicts 1-yr mortality (AUC 81%) among validated CLTI models
--   (Wijnand, JVS 2020). The GermanVasc score (Kreutzburg, EJVES 2022) uses
--   age >80 as the strongest predictor of 5-yr AFS, driven largely by mortality.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID (additional_outcomes.cohort_id)
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--
-- NOTE: No concept ID parameter is used. Death is captured from the OMOP
--   death table directly. ancestor_concept_ids: [] in study_params.yaml.
--
-- COHORT LOGIC:
--   One row per person with a death record in the study window.
--   cohort_start_date = death_date; cohort_end_date = death_date + 1 day.
-- =============================================================================

DELETE FROM @target_database_schema.@target_cohort_table
WHERE cohort_definition_id = @outcome_cohort_id;

INSERT INTO @target_database_schema.@target_cohort_table (
  cohort_definition_id,
  subject_id,
  cohort_start_date,
  cohort_end_date
)
SELECT
  @outcome_cohort_id                    AS cohort_definition_id,
  d.person_id                           AS subject_id,
  CAST(d.death_date AS DATE)            AS cohort_start_date,
  DATEADD(DAY, 1, CAST(d.death_date AS DATE)) AS cohort_end_date
FROM @cdm_database_schema.death d
WHERE
  d.death_date >= CAST('@study_start_date' AS DATE)
  AND d.death_date <= CAST('@study_end_date'   AS DATE);
