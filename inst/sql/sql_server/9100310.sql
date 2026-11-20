-- =============================================================================
-- Cohort 9100310 - all-cause death (death table, NOT limited to observation periods)
--
-- HAND-AUTHORED, AUTHORITATIVE (circe escape hatch, docs/CIRCE_ESCAPE_HATCH.md in strategus-study-template). Do NOT regenerate from
-- inst/cohorts/9100310.json: that JSON is a PLACEHOLDER that degenerates to deaths recorded INSIDE an observation period only, which on
-- Duke misses about half of the deaths within a year of surgery (death is recorded from outside the EHR encounter stream, often after
-- the patient's last observation period ends). Sentinel string: DEATH_FROM_DEATH_TABLE.
--
-- Applied by R/generate_death_cohorts.R BETWEEN the two Strategus stages (CohortGenerator first, then the analysis modules), because
-- Strategus re-renders SQL from the JSON at execution time and never reads this file. Parameters supplied by that function:
-- @cdm_database_schema, @target_database_schema, @target_cohort_table, @target_cohort_id.
-- IRB scope (Pro00119168): only patients in the study's own index cohorts are written.
-- =============================================================================

DELETE FROM @target_database_schema.@target_cohort_table WHERE cohort_definition_id = @target_cohort_id;

-- one row per study patient with a recorded death; entry = end = the death date (DEATH_FROM_DEATH_TABLE)
INSERT INTO @target_database_schema.@target_cohort_table (cohort_definition_id, subject_id, cohort_start_date, cohort_end_date)
SELECT @target_cohort_id, d.person_id, MIN(d.death_date), MIN(d.death_date)
  FROM @cdm_database_schema.death d
 WHERE d.death_date IS NOT NULL
   AND d.person_id IN (SELECT subject_id FROM @target_database_schema.@target_cohort_table WHERE cohort_definition_id IN (9100301, 9100302, 9100303, 9100304, 9100305, 9100361, 9100362, 9100363, 9100364, 9100365))
 GROUP BY d.person_id;
