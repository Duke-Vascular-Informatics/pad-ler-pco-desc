-- =============================================================================
-- cohorts/outcome_wound_complication.sql
-- OUTCOME COHORT — Wound Complication: SSI / Dehiscence / Graft Infection (Tier 2)
--
-- CLINICAL RATIONALE:
--   Surgical site infection, wound dehiscence, and prosthetic graft infection
--   following lower extremity revascularization. Rodriguez et al. (Vasc Med
--   2021): wound care is the dominant patient concern in CLTI — patients are
--   overwhelmed by the burden of wound management. Welling et al. (JVS 2025):
--   the WIfI wound severity score is the best validated limb severity measure
--   (AUC 78.8%) recommended in the Global Vascular Guidelines PLAN framework.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID (additional_outcomes.cohort_id)
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for wound complication conditions
--
-- COHORT LOGIC:
--   First occurrence of a wound complication condition in the study window.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_wound_complication.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"wound_complication" in study_params.yaml additional_outcomes and re-run. '
    'Use: Rscript scripts/concept_lookup.R "surgical site infection" Condition',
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
    -- Wound complication ancestor concept IDs: set in study_params.yaml.
    -- Should include ancestors for SSI, wound dehiscence, and graft infection
    -- so all relevant descendants are captured via concept_ancestor rollup.
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND co.condition_start_date >= CAST('@study_start_date' AS DATE)
    AND co.condition_start_date <= CAST('@study_end_date'   AS DATE)
) first_outcome
WHERE first_outcome.rn = 1;
