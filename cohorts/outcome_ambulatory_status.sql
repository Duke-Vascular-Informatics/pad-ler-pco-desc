-- =============================================================================
-- cohorts/outcome_ambulatory_status.sql
-- OUTCOME COHORT — Loss of Independent Ambulation (Group B)
--
-- CLINICAL RATIONALE:
--   Documented ambulatory deficit or mobility impairment after lower extremity
--   revascularization. Suckow (JVS): CLTI patients rank mobility and
--   independence as their #1 priority, above pain, wounds, and mental health.
--   Khan (JVS): ambulatory status is an adjunct decision-making tool following
--   WIfI assessment. Shan (ANZ J Surg): "independence as key to life
--   satisfaction" — dominant QoL theme across qualitative CLTI interviews.
--
-- CONCEPT SET SOURCE:
--   Adapted from phenotype_library/catalog.yaml id=ambulatory_deficit
--   (verified 2026-05-12). Four SNOMED Observation-domain ancestors, OR logic:
--     4012645  "Walking aid use"      — walking device documentation
--     437643   "Abnormal gait"        — documented gait disorder
--     439405   "Walking disability"   — disability classification
--     36714126 "Difficulty walking"   — broadest clinical finding
--   Any one of these in the observation table flags ambulatory impairment.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      SNOMED Observation ancestor concept IDs for
--                             ambulatory impairment (see concept set above)
--
-- COHORT LOGIC:
--   First observation of any ambulatory-deficit concept in the study window
--   per person. Queries the observation table using concept_ancestor rollup.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_ambulatory_status.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"ambulatory_status" in study_params.yaml additional_outcomes. '
    'See phenotype_library/catalog.yaml id=ambulatory_deficit for verified '
    'concept IDs [4012645, 437643, 439405, 36714126].',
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
  @outcome_cohort_id                              AS cohort_definition_id,
  first_obs.person_id                             AS subject_id,
  first_obs.observation_date                      AS cohort_start_date,
  DATEADD(DAY, 1, first_obs.observation_date)    AS cohort_end_date
FROM (
  SELECT
    o.person_id,
    CAST(o.observation_date AS DATE) AS observation_date,
    ROW_NUMBER() OVER (
      PARTITION BY o.person_id
      ORDER BY o.observation_date
    ) AS rn
  FROM @cdm_database_schema.observation o
  INNER JOIN @cdm_database_schema.concept_ancestor ca
    ON ca.descendant_concept_id = o.observation_concept_id
  WHERE
    -- Ambulatory impairment observation concepts (OR logic — any one triggers).
    -- Four SNOMED ancestors from catalog.yaml id=ambulatory_deficit:
    --   4012645 "Walking aid use", 437643 "Abnormal gait",
    --   439405 "Walking disability", 36714126 "Difficulty walking".
    -- Set in study_params.yaml ancestor_concept_ids for "ambulatory_status".
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND o.observation_date >= CAST('@study_start_date' AS DATE)
    AND o.observation_date <= CAST('@study_end_date'   AS DATE)
) first_obs
WHERE first_obs.rn = 1;
