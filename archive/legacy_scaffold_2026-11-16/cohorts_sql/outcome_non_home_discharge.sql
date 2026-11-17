-- =============================================================================
-- cohorts/outcome_non_home_discharge.sql
-- OUTCOME COHORT — Non-home Discharge (SNF/Rehab/LTAC) (Group C)
--
-- CLINICAL RATIONALE:
--   Discharge to any destination other than home following an inpatient
--   admission. Captures SNF, inpatient rehabilitation facility (IRF), long-term
--   acute care (LTAC), and other non-home placements as a composite marker of
--   functional decline and care dependency after lower extremity revascularization.
--   Suckow (JVS): independence is the #1 CLTI patient priority. Khan (JVS):
--   ambulatory status as adjunct decision tool post-WIfI. Goodney (JVS): PROMs
--   systematic review highlighting functional recovery as a gap in CLTI research.
--
-- CONCEPT SET SOURCE:
--   Adapted from phenotype_library/catalog.yaml id=non_home_discharge (verified)
--   and cohorts/outcome_nhd.sql in pad-oler-nhd-val / pad-amp-nhd-val.
--   Home discharge is resolved DYNAMICALLY from the live vocabulary via a CTE
--   rather than a hard-coded positive list — non-home = everything else with a
--   known (non-NULL, non-zero) discharged_to_concept_id. Three anchor groups:
--     1. UB-04 NUBC codes '01' (routine home) and '06' (home health service)
--     2. CMS Place of Service concept 8536 "Home"
--     3. 'Maps to' targets of the UB-04 anchors above
--   This approach is robust across vocabulary versions and ETL implementations.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--
-- NOTE: ancestor_concept_ids must be set to [] in study_params.yaml for this
--   outcome — the R/cohorts.R concept-ID guard is disabled because disposition
--   is classified via the home-set CTE, not an ancestor concept rollup.
--
-- COHORT LOGIC:
--   Inpatient visit (visit_concept_id = 9201) whose discharged_to_concept_id
--   is non-null, non-zero, and NOT in the home discharge concept set.
--   One row per qualifying visit per person. Cohort date = discharge date
--   (visit_end_date, or visit_start_date + 1 if end date is NULL).
-- =============================================================================

DELETE FROM @target_database_schema.@target_cohort_table
WHERE cohort_definition_id = @outcome_cohort_id;

-- Resolve the home discharge concept set from the live vocabulary.
-- Unioning all three anchor groups into a flat list of concept IDs that are
-- treated as "home" for the purpose of classifying discharge disposition.
WITH home_concepts AS (

  -- Anchor 1: UB-04 NUBC patient discharge codes 01 and 06
  SELECT concept_id AS home_concept_id
  FROM @cdm_database_schema.concept
  WHERE vocabulary_id   = 'UB04 Pt dis status'
    AND concept_code   IN ('01', '06')
    AND invalid_reason IS NULL

  UNION

  -- Anchor 2: CMS Place of Service standard concept "Home"
  -- Concept 8536 used directly for ETLs that write OMOP-suggested standard concepts.
  SELECT 8536 AS home_concept_id

  UNION

  -- Anchor 3: 'Maps to' targets of the UB04 anchors above.
  -- In OMOP vocab v5.0 2024-10-01+: code 01 -> 581476 (Home Visit), code 06 -> 8536 (Home).
  -- Including both anchors AND their Maps-to targets ensures the NOT IN filter works
  -- regardless of whether the ETL stored the raw NUBC source concept or the standard target.
  SELECT cr.concept_id_2 AS home_concept_id
  FROM @cdm_database_schema.concept_relationship cr
  INNER JOIN @cdm_database_schema.concept anchor
    ON  anchor.concept_id    = cr.concept_id_1
    AND anchor.vocabulary_id = 'UB04 Pt dis status'
    AND anchor.concept_code IN ('01', '06')
    AND anchor.invalid_reason IS NULL
  WHERE cr.relationship_id = 'Maps to'
    AND cr.invalid_reason  IS NULL

)

INSERT INTO @target_database_schema.@target_cohort_table (
  cohort_definition_id,
  subject_id,
  cohort_start_date,
  cohort_end_date
)
SELECT
  @outcome_cohort_id                                                          AS cohort_definition_id,
  vo.person_id                                                                AS subject_id,

  -- Discharge date = cohort start. Substitute visit_start_date + 1 when
  -- visit_end_date is NULL (edge case in synthetic or claims data).
  CAST(COALESCE(vo.visit_end_date,
                DATEADD(DAY, 1, vo.visit_start_date)) AS DATE)              AS cohort_start_date,

  -- Cohort end = discharge date + 1 day.
  DATEADD(DAY, 1,
    CAST(COALESCE(vo.visit_end_date,
                  DATEADD(DAY, 1, vo.visit_start_date)) AS DATE))           AS cohort_end_date

FROM @cdm_database_schema.visit_occurrence vo

WHERE
  -- Inpatient stays only.
  vo.visit_concept_id = 9201   -- Inpatient Visit

  -- Index by visit start date to include admissions before study_end_date
  -- even if discharge falls after it.
  AND vo.visit_start_date >= CAST('@study_start_date' AS DATE)
  AND vo.visit_start_date <= CAST('@study_end_date'   AS DATE)

  -- Known discharge disposition only: NULL and 0 excluded.
  -- Unknown disposition is NOT counted as non-home.
  AND vo.discharged_to_concept_id IS NOT NULL
  AND vo.discharged_to_concept_id <> 0

  -- Non-home: discharged_to_concept_id must NOT be in the home set above.
  AND vo.discharged_to_concept_id NOT IN (
    SELECT home_concept_id FROM home_concepts
  );
