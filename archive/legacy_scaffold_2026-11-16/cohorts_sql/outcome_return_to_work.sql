-- =============================================================================
-- cohorts/outcome_return_to_work.sql
-- OUTCOME COHORT — Return to Work / Prior Activity (Group C)
--
-- CLINICAL RATIONALE:
--   Work disability or loss of occupational capacity after lower extremity
--   revascularization. Smolderen/PORTRAIT (Vasc Med 2023): return to work
--   was rated with the highest variability (SD 3.58) among all treatment
--   goals, reflecting heterogeneous patient priorities. Suckow (JVS);
--   Aitken (J Surg Res): social function and role return as distinct themes.
--
-- IMPORTANT CAVEAT:
--   Employment and occupational activity status are not routinely captured in
--   clinical OMOP CDM data (claims or EHR). This cohort uses work-disability
--   or occupational-incapacity observation/condition codes as a proxy, but
--   this outcome is expected to be severely undercounted in most data sources.
--   A patient-reported survey instrument (e.g., PROMIS Work subscale, or the
--   PORTRAIT survey) is the appropriate primary measure for this outcome.
--   Consider this cohort exploratory only pending data quality review.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for work disability /
--                             occupational incapacity observation or condition concepts
--
-- COHORT LOGIC:
--   First work-disability or occupational-incapacity observation or condition
--   in the study window per person.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_return_to_work.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"return_to_work" in study_params.yaml additional_outcomes. '
    'Use: Rscript scripts/concept_lookup.R "work disability" Observation',
    16, 1
  );
  RETURN;
}

DELETE FROM @target_database_schema.@target_cohort_table
WHERE cohort_definition_id = @outcome_cohort_id;

-- Attempt observation table first (work disability / employment status codes).
INSERT INTO @target_database_schema.@target_cohort_table (
  cohort_definition_id,
  subject_id,
  cohort_start_date,
  cohort_end_date
)
SELECT
  @outcome_cohort_id                              AS cohort_definition_id,
  first_event.person_id                           AS subject_id,
  first_event.event_date                          AS cohort_start_date,
  DATEADD(DAY, 1, first_event.event_date)        AS cohort_end_date
FROM (
  SELECT
    o.person_id,
    CAST(o.observation_date AS DATE) AS event_date,
    ROW_NUMBER() OVER (
      PARTITION BY o.person_id
      ORDER BY o.observation_date
    ) AS rn
  FROM @cdm_database_schema.observation o
  INNER JOIN @cdm_database_schema.concept_ancestor ca
    ON ca.descendant_concept_id = o.observation_concept_id
  WHERE
    -- Work disability / occupational incapacity observation concept IDs.
    -- Set in study_params.yaml ancestor_concept_ids for "return_to_work".
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND o.observation_date >= CAST('@study_start_date' AS DATE)
    AND o.observation_date <= CAST('@study_end_date'   AS DATE)
) first_event
WHERE first_event.rn = 1;
