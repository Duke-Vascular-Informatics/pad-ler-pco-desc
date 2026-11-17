-- =============================================================================
-- cohorts/outcome_reintervention.sql
-- OUTCOME COHORT — Reintervention (Repeat Lower Extremity Revascularization) (Tier 2)
--
-- CLINICAL RATIONALE:
--   Open surgical or endovascular repeat revascularization of the lower
--   extremity after an index LER procedure. Component of the MALE composite
--   outcome. Welling et al. (JVS 2025): reintervention is captured in the
--   FINNVASC and PREVENT III outcome frameworks. Wijnand et al. (JVS 2020):
--   secondary procedural endpoint in CLTI RCT validation.
--
-- PARAMETERS (injected from study_params.yaml via R/cohorts.R):
--   @cdm_database_schema      CDM schema
--   @target_database_schema   Results schema prefix
--   @target_cohort_table      Cohort table name
--   @outcome_cohort_id        Cohort definition ID (additional_outcomes.cohort_id)
--   @study_start_date         Study start date
--   @study_end_date           Study end date
--   @outcome_concept_ids      Ancestor concept IDs for LER revascularization procedures
--
-- COHORT LOGIC:
--   First repeat revascularization procedure in the study window per person.
--   The "repeat" (post-index) constraint is applied in Step 8 by filtering
--   to outcome events occurring after the target cohort start date.
--   Queries procedure_occurrence (not condition_occurrence).
-- =============================================================================

{@outcome_concept_ids == "0"} ? {
  RAISERROR(
    'SETUP REQUIRED - outcome_reintervention.sql: outcome_concept_ids = 0 '
    'placeholder has not been replaced. Set ancestor_concept_ids for '
    '"reintervention" in study_params.yaml additional_outcomes and re-run. '
    'Use: Rscript scripts/concept_lookup.R "lower extremity bypass" Procedure',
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
    -- LER revascularization ancestor concept IDs: set ancestor_concept_ids for
    -- "reintervention" in study_params.yaml. Should include ancestor concepts for
    -- open bypass (femoral-popliteal, tibial) AND endovascular procedures
    -- (PTA, stenting, atherectomy) so all descendants are rolled up.
    ca.ancestor_concept_id IN (@outcome_concept_ids)
    AND po.procedure_date >= CAST('@study_start_date' AS DATE)
    AND po.procedure_date <= CAST('@study_end_date'   AS DATE)
) first_outcome
WHERE first_outcome.rn = 1;
