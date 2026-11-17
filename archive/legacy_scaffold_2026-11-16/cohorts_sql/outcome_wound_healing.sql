-- =============================================================================
-- cohorts/outcome_wound_healing.sql
-- OUTCOME COHORT — Wound Healing (Group B)
--
-- CLINICAL RATIONALE:
--   Wound closure and repair procedures as a proxy for wound healing after
--   lower extremity revascularization. Rodriguez et al. (Vasc Med 2021):
--   wound resolution is the central patient goal in CLTI — patients are
--   overwhelmed by the care burden of non-healing wounds. Welling et al.
--   (JVS 2025): WIfI wound severity component predicts limb outcomes.
--
-- IMPORTANT CAVEAT:
--   Positive healing events (wound closure) are inconsistently coded in claims
--   and EHR data. Wound closure procedure codes are the best available OMOP
--   proxy, but this outcome will likely undercount true healing events.
--   Complement with absence of ongoing wound condition codes over a defined
--   follow-up window in the Step 8 analysis if data quality supports it.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for wound closure/repair procedures
--
-- COHORT LOGIC:
--   First wound closure or repair procedure in the study window per person.
--   Queries procedure_occurrence.
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_wound_healing.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"wound_healing" in study_params.yaml additional_outcomes. '
    'Use: Rscript scripts/concept_lookup.R "wound closure" Procedure',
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
  first_outcome.person_id                         AS subject_id,
  first_outcome.procedure_date                    AS cohort_start_date,
  DATEADD(DAY, 1, first_outcome.procedure_date)  AS cohort_end_date
FROM (
  SELECT
    po.person_id,
    CAST(po.procedure_date AS DATE) AS procedure_date,
    ROW_NUMBER() OVER (
      PARTITION BY po.person_id
      ORDER BY po.procedure_date
    ) AS rn
  FROM @cdm_database_schema.procedure_occurrence po
  INNER JOIN @cdm_database_schema.concept_ancestor ca
    ON ca.descendant_concept_id = po.procedure_concept_id
  WHERE
    -- Wound closure/repair ancestor concept IDs. Should include ancestors for
    -- primary closure, skin graft, flap repair, and debridement with closure
    -- so all relevant descendants are captured via concept_ancestor rollup.
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND po.procedure_date >= CAST('@study_start_date' AS DATE)
    AND po.procedure_date <= CAST('@study_end_date'   AS DATE)
) first_outcome
WHERE first_outcome.rn = 1;
