-- =============================================================================
-- cohorts/outcome_stroke_with_deficit.sql
-- OUTCOME COHORT — Stroke with Residual Neurological Deficit (Group A)
--
-- CLINICAL RATIONALE:
--   Stroke resulting in lasting neurological impairment, captured using ICD-10
--   I69.x (sequelae of cerebrovascular disease) and equivalent SNOMED concepts
--   that specifically encode residual deficits: hemiplegia, aphasia, dysphagia,
--   cognitive deficits, and monoplegia following cerebrovascular disease.
--   This approach (Option A) uses single-step condition codes rather than a
--   temporal two-step phenotype, making it portable across data sources and
--   well-suited to claims-based OMOP data where I69.x codes are the standard
--   mechanism for documenting post-stroke sequelae at follow-up visits.
--
--   Ravindhran et al. (Ann Vasc Surg 2024): stroke as component of MACE.
--   Suckow (JVS): CLTI patients rank mobility #1 — stroke disability directly
--   threatens independence. Shan (ANZ J Surg): "change in identity when
--   continuity is needed" as dominant CLTI QoL theme.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for ICD I69.x stroke sequelae
--                             and SNOMED stroke-with-deficit conditions
--
-- COHORT LOGIC:
--   First occurrence of a stroke-with-deficit condition (I69.x / SNOMED
--   sequelae) in the study window per person.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_stroke_with_deficit.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"stroke_with_deficit" in study_params.yaml additional_outcomes. '
    'Use: Rscript scripts/concept_lookup.R "sequelae of stroke" Condition',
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
    -- I69.x sequelae ancestor concept IDs: covers hemiplegia, aphasia,
    -- dysphagia, cognitive deficit, and monoplegia following cerebrovascular
    -- disease. Set in study_params.yaml ancestor_concept_ids for
    -- "stroke_with_deficit". All descendants captured via concept_ancestor.
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND co.condition_start_date >= CAST('@study_start_date' AS DATE)
    AND co.condition_start_date <= CAST('@study_end_date'   AS DATE)
) first_outcome
WHERE first_outcome.rn = 1;
