-- =============================================================================
-- cohorts/outcome_mi.sql
-- OUTCOME COHORT — Myocardial Infarction (Tier 1 MACE component)
--
-- CLINICAL RATIONALE:
--   Acute myocardial infarction (STEMI, NSTEMI) after lower extremity
--   revascularization. Component of the MACE composite outcome. Ravindhran
--   et al. (Ann Vasc Surg 2024) demonstrate ML prediction of MACE at 5 yr
--   with AUC 0.963 in PAD cohorts. Wijnand et al. (JVS 2020) cite MI as a
--   secondary cardiovascular endpoint in CLTI RCT validation.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID (additional_outcomes.cohort_id)
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for acute MI conditions
--
-- COHORT LOGIC:
--   First occurrence of an acute MI condition in the study window per person.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_mi.sql: outcome_concept_ids = 0 placeholder '
    'has not been replaced. Set ancestor_concept_ids for "mi" in '
    'study_params.yaml additional_outcomes and re-run. '
    'Use: Rscript scripts/concept_lookup.R "myocardial infarction" Condition',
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
  @outcome_cohort_id                               AS cohort_definition_id,
  first_outcome.person_id                          AS subject_id,
  first_outcome.condition_start_date               AS cohort_start_date,
  ISNULL(
    first_outcome.condition_end_date,
    DATEADD(DAY, 1, first_outcome.condition_start_date)
  )                                                AS cohort_end_date
FROM (
  SELECT
    co.person_id,
    CAST(co.condition_start_date AS DATE) AS condition_start_date,
    CAST(co.condition_end_date   AS DATE) AS condition_end_date,
    ROW_NUMBER() OVER (
      PARTITION BY co.person_id
      ORDER BY co.condition_start_date
    ) AS rn
  FROM @cdm_database_schema.condition_occurrence co
  INNER JOIN @cdm_database_schema.concept_ancestor ca
    ON ca.descendant_concept_id = co.condition_concept_id
  WHERE
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND co.condition_start_date >= CAST('@study_start_date' AS DATE)
    AND co.condition_start_date <= CAST('@study_end_date'   AS DATE)
) first_outcome
WHERE first_outcome.rn = 1;
