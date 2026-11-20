-- =============================================================================
-- Cohort 9100348 - outcome 9100318 OR death (competing-event composite; death from the death table)
--
-- HAND-AUTHORED, AUTHORITATIVE (circe escape hatch, docs/CIRCE_ESCAPE_HATCH.md in strategus-study-template). Do NOT regenerate from
-- inst/cohorts/9100348.json: that JSON is a PLACEHOLDER that degenerates to deaths recorded INSIDE an observation period only, which on
-- Duke misses about half of the deaths within a year of surgery (death is recorded from outside the EHR encounter stream, often after
-- the patient's last observation period ends). Sentinel string: DEATH_FROM_DEATH_TABLE.
--
-- Applied by R/generate_death_cohorts.R BETWEEN the two Strategus stages (CohortGenerator first, then the analysis modules), because
-- Strategus re-renders SQL from the JSON at execution time and never reads this file. Parameters supplied by that function:
-- @cdm_database_schema, @target_database_schema, @target_cohort_table, @target_cohort_id.
-- IRB scope (Pro00119168): only patients in the study's own index cohorts are written.
-- =============================================================================

DELETE FROM @target_database_schema.@target_cohort_table WHERE cohort_definition_id = @target_cohort_id;

-- Union of the outcome's events (circe cohort 9100318) and deaths (hand-authored cohort 9100310) for study patients, collapsed into
-- eras with pad 0 exactly as the circe composite did (events overlapping or touching on the same day merge). DEATH_FROM_DEATH_TABLE
WITH u AS (
  SELECT subject_id, cohort_start_date AS s, cohort_end_date AS e
    FROM @target_database_schema.@target_cohort_table
   WHERE cohort_definition_id IN (9100318, 9100310)
     AND subject_id IN (SELECT subject_id FROM @target_database_schema.@target_cohort_table WHERE cohort_definition_id IN (9100301, 9100302, 9100303, 9100304, 9100305, 9100361, 9100362, 9100363, 9100364, 9100365))),
o AS (
  SELECT subject_id, s, e,
         MAX(e) OVER (PARTITION BY subject_id ORDER BY s, e ROWS BETWEEN UNBOUNDED PRECEDING AND 1 PRECEDING) AS prev_max
    FROM u),
g AS (
  SELECT subject_id, s, e,
         SUM(CASE WHEN prev_max IS NULL OR s > prev_max THEN 1 ELSE 0 END)
             OVER (PARTITION BY subject_id ORDER BY s, e ROWS UNBOUNDED PRECEDING) AS island
    FROM o)
INSERT INTO @target_database_schema.@target_cohort_table (cohort_definition_id, subject_id, cohort_start_date, cohort_end_date)
SELECT @target_cohort_id, subject_id, MIN(s), MAX(e)
  FROM g
 GROUP BY subject_id, island;
