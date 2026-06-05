-- =============================================================================
-- cohorts/outcome_afs.sql
-- OUTCOME COHORT — Amputation-free Survival (AFS) Composite (Tier 1)
--
-- CLINICAL RATIONALE:
--   Amputation-free survival is the dominant composite endpoint across all
--   major CLTI prognostic models and trials — GermanVasc (Kreutzburg, EJVES
--   2022), BASIL, FINNVASC, PREVENT III (Wijnand, JVS 2020), and the Welling
--   (JVS 2025) systematic review. 5-yr AFS ranges from 12% (highest-risk CLTI)
--   to 88% (lowest-risk IC) in the GermanVasc cohort (n = 87,293).
--
-- COMPOSITE DEFINITION:
--   First event of: major amputation (AKA/BKA) OR all-cause mortality.
--   Cohort IDs are driven by composite_cohort_ids in study_params.yaml.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema (unused — composite joins cohort table)
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID for AFS (additional_outcomes.cohort_id)
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @component_cohort_ids     Cohort IDs to union: major_amputation (2), all_cause_mortality (3)
--
-- BUILD ORDER: Cohort IDs in @component_cohort_ids must already be built before
--   this SQL runs. The additional_outcomes list in study_params.yaml is ordered
--   to guarantee this.
--
-- COHORT LOGIC:
--   Unions all component cohort rows, then takes the earliest event per person.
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
  @outcome_cohort_id          AS cohort_definition_id,
  first_event.subject_id,
  first_event.cohort_start_date,
  first_event.cohort_end_date
FROM (
  SELECT
    subject_id,
    cohort_start_date,
    cohort_end_date,
    -- Take the earliest of the component events per person.
    ROW_NUMBER() OVER (
      PARTITION BY subject_id
      ORDER BY cohort_start_date
    ) AS rn
  FROM @target_database_schema.@target_cohort_table
  WHERE cohort_definition_id IN (@component_cohort_ids)
    AND cohort_start_date >= CAST('@study_start_date' AS DATE)
    AND cohort_start_date <= CAST('@study_end_date'   AS DATE)
) first_event
WHERE first_event.rn = 1;
