-- =============================================================================
-- cohorts/outcome_unrelated_readmission.sql
-- OUTCOME COHORT — Non-vascular Readmission (Group C)
--
-- CLINICAL RATIONALE:
--   Inpatient readmission where NO condition recorded during the visit is
--   within the vascular/PAD concept hierarchy — i.e., the hospitalization is
--   driven by comorbid disease unrelated to the index revascularization.
--   Byrnes (Innovation in Aging 2021): comorbidity burden in PAD. Smolderen/
--   PORTRAIT (Vasc Med 2023): patients recognize lifelong disease management
--   burden beyond the vascular disease itself.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Same broadly vascular/PAD ancestor concept IDs used
--                             in outcome_related_readmission.sql — applied here
--                             as the EXCLUSION set. Use the same concept IDs as
--                             ancestor_concept_ids for "related_readmission".
--
-- COHORT LOGIC:
--   Inpatient visit (visit_concept_id = 9201) where NO condition recorded
--   during the visit is within the vascular/PAD concept hierarchy.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_unrelated_readmission.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"unrelated_readmission" in study_params.yaml (same vascular concept set '
    'as related_readmission, applied as exclusion). '
    'Use: Rscript scripts/concept_lookup.R "peripheral artery disease" Condition',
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
  vo.visit_concept_id = 9201   -- Inpatient Visit
  AND vo.visit_start_date >= CAST('@study_start_date' AS DATE)
  AND vo.visit_start_date <= CAST('@study_end_date'   AS DATE)
  -- Exclude visits where any recorded condition is within the vascular/PAD
  -- concept hierarchy — those are captured in outcome_related_readmission.
  AND NOT EXISTS (
    SELECT 1
    FROM @cdm_database_schema.condition_occurrence co
    INNER JOIN @cdm_database_schema.concept_ancestor ca
      ON ca.descendant_concept_id = co.condition_concept_id
    WHERE
      co.person_id           = vo.person_id
      AND co.visit_occurrence_id = vo.visit_occurrence_id
      AND ca.ancestor_concept_id IN (@outcome_concept_ids)
  );
