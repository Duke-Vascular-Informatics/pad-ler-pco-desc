-- =============================================================================
-- cohorts/outcome_readmission_30d.sql
-- OUTCOME COHORT — Unplanned 30-day Readmission (Tier 2)
--
-- CLINICAL RATIONALE:
--   Any inpatient readmission after lower extremity revascularization.
--   Standard perioperative quality metric. The "30-day" constraint (i.e.,
--   readmission occurring within 30 days of the index procedure) is applied
--   in Step 8 via prediction_window_days = 30, not here in the cohort SQL.
--   This cohort captures all inpatient visits so the analysis can use any
--   time window. Wijnand et al. (JVS 2020): readmission is an implicit
--   component of the CLTI perioperative outcome framework.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID (additional_outcomes.cohort_id)
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--
-- NOTE: No concept ID parameter is used. Readmission is identified via
--   visit_concept_id = 9201 (Inpatient Visit) in visit_occurrence.
--   ancestor_concept_ids: [] in study_params.yaml.
--
-- LIMITATION: OMOP visit_occurrence does not have an "unplanned" flag.
--   This cohort captures all inpatient visits. Planned admissions (e.g.,
--   staged procedures) cannot be excluded without additional logic.
--
-- COHORT LOGIC:
--   All inpatient visits per person within the study window (first per person).
--   The post-index readmission filter is applied in Step 8.
-- =============================================================================

DELETE FROM @target_database_schema.@target_cohort_table
WHERE cohort_definition_id = @outcome_cohort_id;

INSERT INTO @target_database_schema.@target_cohort_table (
  cohort_definition_id,
  subject_id,
  cohort_start_date,
  cohort_end_date
)
SELECT
  @outcome_cohort_id                                       AS cohort_definition_id,
  first_admission.person_id                                AS subject_id,
  first_admission.visit_start_date                         AS cohort_start_date,
  ISNULL(
    first_admission.visit_end_date,
    DATEADD(DAY, 1, first_admission.visit_start_date)
  )                                                        AS cohort_end_date
FROM (
  SELECT
    vo.person_id,
    CAST(vo.visit_start_date AS DATE) AS visit_start_date,
    CAST(vo.visit_end_date   AS DATE) AS visit_end_date,
    ROW_NUMBER() OVER (
      PARTITION BY vo.person_id
      ORDER BY vo.visit_start_date
    ) AS rn
  FROM @cdm_database_schema.visit_occurrence vo
  WHERE
    vo.visit_concept_id = 9201  -- Inpatient Visit (OMOP standard concept)
    AND vo.visit_start_date >= CAST('@study_start_date' AS DATE)
    AND vo.visit_start_date <= CAST('@study_end_date'   AS DATE)
) first_admission
WHERE first_admission.rn = 1;
