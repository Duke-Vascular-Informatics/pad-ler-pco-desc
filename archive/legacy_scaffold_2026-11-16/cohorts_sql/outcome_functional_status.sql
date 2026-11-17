-- =============================================================================
-- cohorts/outcome_functional_status.sql
-- OUTCOME COHORT — Functional Status Decline (Group C)
--
-- CLINICAL RATIONALE:
--   Decline in a standardized functional assessment score (Barthel Index,
--   Katz ADL Index, or equivalent) recorded in the OMOP measurement table.
--   Suckow (JVS); Shan (ANZ J Surg); Aitken (J Surg Res): physical and
--   social function limitations are distinct CLTI patient-experience themes.
--   Goodney (JVS, systematic review of PROMs in CLTI): highlights the gap
--   in validated patient-reported outcome instruments for CLTI.
--
-- IMPORTANT CAVEAT:
--   Structured functional assessment scores (Barthel Index, Katz ADL) appear
--   in the OMOP measurement table only when explicitly documented and mapped
--   by the ETL. Coverage is highly source-dependent and often absent in
--   claims-based data. Verify measurement table coverage before relying on
--   this outcome:
--     SELECT COUNT(*) FROM measurement
--     WHERE measurement_concept_id IN (<Barthel/Katz concept IDs>)
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Measurement concept IDs for Barthel/Katz/functional
--                             assessment instruments
--
-- COHORT LOGIC:
--   First functional assessment measurement in the study window per person.
--   Actual score comparison (decline vs baseline) is performed in Step 8.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_functional_status.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"functional_status_decline" in study_params.yaml additional_outcomes. '
    'Use: Rscript scripts/concept_lookup.R "Barthel index" Measurement',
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
  first_measure.person_id                         AS subject_id,
  first_measure.measurement_date                  AS cohort_start_date,
  DATEADD(DAY, 1, first_measure.measurement_date) AS cohort_end_date
FROM (
  SELECT
    m.person_id,
    CAST(m.measurement_date AS DATE) AS measurement_date,
    ROW_NUMBER() OVER (
      PARTITION BY m.person_id
      ORDER BY m.measurement_date
    ) AS rn
  FROM @cdm_database_schema.measurement m
  INNER JOIN @cdm_database_schema.concept_ancestor ca
    ON ca.descendant_concept_id = m.measurement_concept_id
  WHERE
    -- Functional assessment measurement concept IDs (Barthel, Katz, or
    -- equivalent). Set in study_params.yaml ancestor_concept_ids for
    -- "functional_status_decline".
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND m.measurement_date >= CAST('@study_start_date' AS DATE)
    AND m.measurement_date <= CAST('@study_end_date'   AS DATE)
) first_measure
WHERE first_measure.rn = 1;
