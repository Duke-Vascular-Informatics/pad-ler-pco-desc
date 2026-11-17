-- =============================================================================
-- cohorts/outcome_major_amputation.sql
-- OUTCOME COHORT — Major Amputation (AKA/BKA) (Tier 1)
--
-- CLINICAL RATIONALE:
--   Above-knee and below-knee amputation after lower extremity revascularization
--   for CLTI. Primary endpoint in the GermanVasc score (Kreutzburg, EJVES 2022),
--   BASIL, FINNVASC, and PREVENT III prognostic models (Wijnand, JVS 2020).
--   Primary event in the Welling (JVS 2025) systematic review of prognostic
--   tests. Also the limb-loss component of the AFS and MALE composites.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID (additional_outcomes.cohort_id)
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for AKA/BKA procedure concepts
--
-- COHORT LOGIC:
--   First AKA or BKA procedure in the study window per person.
--   Queries procedure_occurrence (not condition_occurrence).
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_major_amputation.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"major_amputation" in study_params.yaml additional_outcomes and re-run. '
    'Use: Rscript scripts/concept_lookup.R "below knee amputation" Procedure',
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
  first_outcome.person_id                         AS subject_id,
  first_outcome.procedure_date                    AS cohort_start_date,
  DATEADD(DAY, 1, first_outcome.procedure_date)  AS cohort_end_date
FROM (
  SELECT
    po.person_id,
    CAST(po.procedure_date AS DATE) AS procedure_date,
    ROW_NUMBER() OVER (
      PARTITION BY po.person_id
      ORDER BY po.procedure_date
    ) AS rn
  FROM @cdm_database_schema.procedure_occurrence po
  INNER JOIN @cdm_database_schema.concept_ancestor ca
    ON ca.descendant_concept_id = po.procedure_concept_id
  WHERE
    -- AKA/BKA ancestor concept IDs: set ancestor_concept_ids for "major_amputation"
    -- in study_params.yaml. All descendant procedure concepts (CPT4, SNOMED)
    -- are captured automatically via concept_ancestor rollup.
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND po.procedure_date >= CAST('@study_start_date' AS DATE)
    AND po.procedure_date <= CAST('@study_end_date'   AS DATE)
) first_outcome
WHERE first_outcome.rn = 1;
