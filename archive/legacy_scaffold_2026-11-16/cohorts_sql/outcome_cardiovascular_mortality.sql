-- =============================================================================
-- cohorts/outcome_cardiovascular_mortality.sql
-- OUTCOME COHORT — Cardiovascular / Disease-related Mortality (Group A)
--
-- CLINICAL RATIONALE:
--   Death attributed to a cardiovascular or vascular cause after lower extremity
--   revascularization. Wijnand et al. (JVS 2020): cardiovascular complications
--   are a secondary endpoint in CLTI RCT validation. Kreutzburg (EJVES 2022):
--   cardiac predictors are among the top GermanVasc variables.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for cardiovascular cause-of-death
--                             concepts (cause_concept_id in the death table)
--
-- IMPORTANT CAVEAT:
--   The OMOP death.cause_concept_id field is frequently NULL or inconsistently
--   populated in claims and EHR data. This outcome may be substantially
--   undercounted depending on the completeness of the source data. Review
--   SELECT COUNT(*) FROM death WHERE cause_concept_id IS NOT NULL before
--   relying on this outcome for analysis.
--
-- COHORT LOGIC:
--   Death records where cause_concept_id is within the cardiovascular
--   cause-of-death concept hierarchy.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_cardiovascular_mortality.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"cardiovascular_mortality" in study_params.yaml additional_outcomes. '
    'Use: Rscript scripts/concept_lookup.R "cardiovascular disease" Condition',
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
  d.person_id                                           AS subject_id,
  CAST(d.death_date AS DATE)                           AS cohort_start_date,
  DATEADD(DAY, 1, CAST(d.death_date AS DATE))         AS cohort_end_date
FROM @cdm_database_schema.death d
INNER JOIN @cdm_database_schema.concept_ancestor ca
  ON ca.descendant_concept_id = d.cause_concept_id
WHERE
  -- Filter to cardiovascular / vascular causes of death via concept_ancestor rollup.
  ca.ancestor_concept_id IN (@outcome_concept_ids)
  AND d.death_date >= CAST('@study_start_date' AS DATE)
  AND d.death_date <= CAST('@study_end_date'   AS DATE);
