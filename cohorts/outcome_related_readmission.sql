-- =============================================================================
-- cohorts/outcome_related_readmission.sql
-- OUTCOME COHORT — Vascular-related Readmission (Group C)
--
-- CLINICAL RATIONALE:
--   Inpatient readmission where the primary condition recorded during the visit
--   is within the broadly vascular/PAD disease concept hierarchy. Captures
--   hospitalizations directly driven by the underlying vascular disease or its
--   complications (limb ischemia, graft failure, wound progression, etc.).
--   Wijnand et al. (JVS 2020): perioperative CLTI outcome framework.
--   Aitken (J Surg Res): CLTI intrudes on all life domains.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for broadly vascular/PAD
--                             conditions (used to identify the primary dx
--                             recorded during the inpatient visit)
--
-- COHORT LOGIC:
--   Inpatient visit (visit_concept_id = 9201) where at least one condition
--   recorded during the visit is within the vascular/PAD concept hierarchy.
--   visit_start_date is used as cohort_start_date.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_related_readmission.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"related_readmission" in study_params.yaml additional_outcomes. '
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
SELECT DISTINCT
  @outcome_cohort_id                                    AS cohort_definition_id,
  vo.person_id                                          AS subject_id,
  CAST(vo.visit_start_date AS DATE)                    AS cohort_start_date,
  ISNULL(
    CAST(vo.visit_end_date AS DATE),
    DATEADD(DAY, 1, CAST(vo.visit_start_date AS DATE))
  )                                                     AS cohort_end_date
FROM @cdm_database_schema.visit_occurrence vo
INNER JOIN @cdm_database_schema.condition_occurrence co
  ON co.person_id          = vo.person_id
  AND co.visit_occurrence_id = vo.visit_occurrence_id
INNER JOIN @cdm_database_schema.concept_ancestor ca
  ON ca.descendant_concept_id = co.condition_concept_id
WHERE
  vo.visit_concept_id = 9201   -- Inpatient Visit
  -- At least one condition recorded during this visit is within the
  -- broadly vascular/PAD concept hierarchy.
  AND ca.ancestor_concept_id IN (@outcome_concept_ids)
  AND vo.visit_start_date >= CAST('@study_start_date' AS DATE)
  AND vo.visit_start_date <= CAST('@study_end_date'   AS DATE);
