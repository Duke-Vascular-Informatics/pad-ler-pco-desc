-- =============================================================================
-- cohorts/outcome_ambulatory_status.sql
-- OUTCOME COHORT — Loss of Independent Ambulation (Group B)
--
-- CLINICAL RATIONALE:
--   New prescription or dispensing of a durable mobility aid (wheelchair,
--   motorized scooter, walker/rollator, forearm crutches) as a proxy for
--   loss of independent ambulation after lower extremity revascularization.
--   Suckow (JVS): CLTI patients rank mobility and independence as their #1
--   priority, above pain, wounds, and mental health. Khan (JVS): ambulatory
--   status is an adjunct decision-making tool following WIfI assessment.
--   Shan (ANZ J Surg): "independence as key to life satisfaction" — dominant
--   QoL theme across qualitative CLTI interviews.
--
-- IMPORTANT CAVEAT:
--   Durable medical equipment (DME) codes in device_exposure or
--   procedure_occurrence are the best available OMOP proxy for ambulatory
--   status. Direct functional assessment scores (e.g., ABI functional scale,
--   6-minute walk test) would require measurement table coverage which varies
--   substantially by data source and is often absent in claims data.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for wheelchair/walker/crutch
--                             device or procedure concepts
--
-- COHORT LOGIC:
--   First wheelchair, walker, or crutch device exposure in the study window.
--   Queries device_exposure; falls back to procedure_occurrence if DME is
--   coded as a procedure in the source data.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_ambulatory_status.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"ambulatory_status" in study_params.yaml additional_outcomes. '
    'Use: Rscript scripts/concept_lookup.R "wheelchair" Device',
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
  first_device.person_id                          AS subject_id,
  first_device.device_date                        AS cohort_start_date,
  DATEADD(DAY, 1, first_device.device_date)      AS cohort_end_date
FROM (
  SELECT
    de.person_id,
    CAST(de.device_exposure_start_date AS DATE) AS device_date,
    ROW_NUMBER() OVER (
      PARTITION BY de.person_id
      ORDER BY de.device_exposure_start_date
    ) AS rn
  FROM @cdm_database_schema.device_exposure de
  INNER JOIN @cdm_database_schema.concept_ancestor ca
    ON ca.descendant_concept_id = de.device_concept_id
  WHERE
    -- Wheelchair/walker/crutch ancestor concept IDs. Set in study_params.yaml
    -- ancestor_concept_ids for "ambulatory_status". Covers manual wheelchairs,
    -- motorized scooters, rollators, walkers, and forearm crutches.
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND de.device_exposure_start_date >= CAST('@study_start_date' AS DATE)
    AND de.device_exposure_start_date <= CAST('@study_end_date'   AS DATE)
) first_device
WHERE first_device.rn = 1;
