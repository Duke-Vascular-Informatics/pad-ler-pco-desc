-- =============================================================================
-- cohorts/outcome_chronic_pain.sql
-- OUTCOME COHORT — Chronic Pain (Group B)
--
-- CLINICAL RATIONALE:
--   New chronic or neuropathic pain diagnosis after lower extremity
--   revascularization. Shan (ANZ J Surg): "coping with intractable disease"
--   is a dominant QoL theme across CLTI qualitative interviews. Suckow (JVS):
--   pain is a named patient-priority outcome, ranked below mobility but
--   consistently identified. Smolderen/PORTRAIT (Vasc Med 2023): pain relief
--   rated 9.0/10 importance with high variability (SD 3.58), suggesting
--   heterogeneous patient priorities around pain control.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for chronic pain / neuropathic
--                             pain conditions
--
-- COHORT LOGIC:
--   First chronic or neuropathic pain condition in the study window per person.
--   Consider supplementing with drug_exposure analysis (long-term opioid or
--   gabapentinoid prescriptions) as a corroborating proxy in Step 8.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_chronic_pain.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"chronic_pain" in study_params.yaml additional_outcomes. '
    'Use: Rscript scripts/concept_lookup.R "chronic pain" Condition',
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
    -- Chronic/neuropathic pain ancestor concept IDs. Should include ancestors
    -- for chronic pain syndrome, neuropathic pain, peripheral neuropathic pain,
    -- and chronic limb pain so descendants are captured via concept_ancestor.
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND co.condition_start_date >= CAST('@study_start_date' AS DATE)
    AND co.condition_start_date <= CAST('@study_end_date'   AS DATE)
) first_outcome
WHERE first_outcome.rn = 1;
