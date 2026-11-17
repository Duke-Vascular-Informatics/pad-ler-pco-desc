-- =============================================================================
-- cohorts/outcome_depression.sql
-- OUTCOME COHORT — Depression / New Psychiatric Diagnosis (Group C)
--
-- CLINICAL RATIONALE:
--   New depressive or anxiety disorder diagnosis after lower extremity
--   revascularization. Shan (ANZ J Surg): "not wanting to be alone" and
--   identity disruption are dominant CLTI QoL themes. Aitken (J Surg Res):
--   emotional function is a distinct theme in CLTI patient experience.
--   Byrnes (Innovation in Aging 2021): QoL and wellbeing are compromised
--   in PAD. Atkins (J Foot Ankle Res): fear and reluctance to seek help
--   as patient-identified barriers in CLTI.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for depressive disorder conditions
--
-- COHORT LOGIC:
--   First depressive or anxiety disorder condition in the study window per person.
--   Consider supplementing with drug_exposure (new antidepressant prescription)
--   as a corroborating proxy in Step 8.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_depression.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"depression" in study_params.yaml additional_outcomes. '
    'Use: Rscript scripts/concept_lookup.R "depressive disorder" Condition',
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
    -- Depressive disorder ancestor concept IDs. Should include ancestors for
    -- major depressive disorder, persistent depressive disorder, and anxiety
    -- disorders so all relevant descendants are captured via concept_ancestor.
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND co.condition_start_date >= CAST('@study_start_date' AS DATE)
    AND co.condition_start_date <= CAST('@study_end_date'   AS DATE)
) first_outcome
WHERE first_outcome.rn = 1;
