# =============================================================================
# R/diagnose_laterality.R — is limb laterality recoverable from the OMOP tables? (diagnostic, not part of the study run)
#
# PURPOSE
#   The repeat-revascularization (9100319) and major-amputation (9100317) outcomes are defined by procedure codes alone, so an event on the OTHER limb
#   is counted (docs/VALIDATION_WORKFLOW.md). This diagnostic measures, inside SQL Server, how much laterality the CDM actually carries, to decide
#   whether the gap can be closed from structured data or needs chart/LLM abstraction. Run it ONCE on the real CDM (PRCC); it is not wired into
#   StrategusCodeToRun.R. IRB scope (Pro00119168): only study patients (index cohorts 9100302-5) are read. Aggregates only; person-level rows never reach R.
#
# WHAT IT MEASURES, for three procedure sets (index LER = cohort 9100301's concept set, repeat LER = 9100319, major amputation = 9100317; the sets
#   are read from inst/cohorts/<id>.json, includeDescendants honoured) among procedure_occurrence rows of the study patients on/after their index date
#   (index set: ON the index date):
#   1. rows / patients
#   2. rows with a non-zero modifier_concept_id, and how many of those modifiers name a side (left / right / bilateral)
#   3. rows whose PROCEDURE concept itself names a side (SNOMED "of left leg" style concepts; CPT4/HCPCS concepts never do)
#   4. rows whose procedure_source_value ends in a side modifier (-LT, -RT, -50, " LT", " RT")
#   5. rows with ANY of 2-4 ("side recoverable from the procedure row")
#   AND, per patient at the index date: a side-bearing DIAGNOSIS (condition concept name containing left / right) within 30 d before to 7 d after the
#   index date, and whether the diagnoses name exactly one side (so the index limb could be inferred and compared with a later event).
#
# DECISION RULE (printed with the result)
#   structured side available on >= 90% of outcome rows AND index side inferable for >= 90% of patients  -> filter outcomes by limb in SQL.
#   otherwise the gap is real: abstract laterality for the outcome events + index (LLM over notes, human-verified sample), or report as a limitation.
#
# OUTPUT  <output_dir>/report_inputs/agg_laterality_diagnostic.csv  (counts below minCellCount are -minCellCount, the study's suppression sentinel)
# =============================================================================

#' @param conceptSetIds cohort ids whose JSON concept sets define each procedure set.
diagnose_laterality <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable,
                                indexIds = 9100302:9100305, setIds = c(index = 9100301L, repeat_ler = 9100319L, major_amp = 9100317L),
                                cohortDir = "inst/cohorts", output_dir = "output", minCellCount = 5L) {
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)
  q <- function(sql, ...) {
    r <- DatabaseConnector::querySql(conn, SqlRender::translate(SqlRender::render(sql, cdm = cdmDatabaseSchema, work = workDatabaseSchema,
           cohort = cohortTable, ids = paste(indexIds, collapse = ","), ...), targetDialect = "sql server"))
    names(r) <- tolower(names(r)); r
  }
  # Concept ids of a cohort JSON's first concept set, split into with/without descendants (excluded items dropped).
  set_ids <- function(id) {
    j <- jsonlite::fromJSON(file.path(cohortDir, paste0(id, ".json")), simplifyVector = FALSE)
    its <- unlist(lapply(j$ConceptSets, function(cs) cs$expression$items), recursive = FALSE)
    its <- Filter(function(i) !isTRUE(i$isExcluded), its)
    cid <- vapply(its, function(i) as.numeric(i$concept$CONCEPT_ID), numeric(1))
    dsc <- vapply(its, function(i) isTRUE(i$includeDescendants), logical(1))
    list(exact = cid[!dsc], desc = cid[dsc])
  }
  # A side word in a concept name or source string. Spaces/hyphens guard against matching inside other words (e.g. "leftover").
  side_name <- "(lower(@col) LIKE '%left%' OR lower(@col) LIKE '%right%' OR lower(@col) LIKE '%bilateral%')"
  rows <- list()
  for (s in names(setIds)) {
    cs <- set_ids(setIds[[s]])
    # Procedure rows of study patients in the set; index set restricted to the index date itself, others on/after it.
    base <- "
WITH pop AS (SELECT subject_id AS person_id, MIN(cohort_start_date) AS idx FROM @work.@cohort WHERE cohort_definition_id IN (@ids) GROUP BY subject_id),
sc AS (SELECT descendant_concept_id AS cid FROM @cdm.concept_ancestor WHERE ancestor_concept_id IN (@dsc) UNION SELECT concept_id FROM @cdm.concept WHERE concept_id IN (@ex)),
pr AS (
  SELECT p.person_id, o.procedure_concept_id, o.modifier_concept_id, o.procedure_source_value,
         c.concept_name AS pname, m.concept_name AS mname
    FROM pop p JOIN @cdm.procedure_occurrence o ON o.person_id = p.person_id
    JOIN sc ON sc.cid = o.procedure_concept_id
    JOIN @cdm.concept c ON c.concept_id = o.procedure_concept_id
    LEFT JOIN @cdm.concept m ON m.concept_id = o.modifier_concept_id AND o.modifier_concept_id <> 0
   WHERE @datecond)"
    dc <- if (s == "index") "o.procedure_date = p.idx" else "o.procedure_date > p.idx"
    sql <- paste0(base, "
SELECT COUNT(*) AS n_rows, COUNT(DISTINCT person_id) AS n_patients,
  SUM(CASE WHEN modifier_concept_id <> 0 THEN 1 ELSE 0 END) AS n_modifier,
  SUM(CASE WHEN modifier_concept_id <> 0 AND ", gsub("@col", "mname", side_name, fixed = TRUE), " THEN 1 ELSE 0 END) AS n_modifier_names_side,
  SUM(CASE WHEN ", gsub("@col", "pname", side_name, fixed = TRUE), " THEN 1 ELSE 0 END) AS n_concept_names_side,
  SUM(CASE WHEN procedure_source_value LIKE '%-LT' OR procedure_source_value LIKE '%-RT' OR procedure_source_value LIKE '%-50'
            OR procedure_source_value LIKE '% LT' OR procedure_source_value LIKE '% RT' THEN 1 ELSE 0 END) AS n_source_side,
  SUM(CASE WHEN (modifier_concept_id <> 0 AND ", gsub("@col", "mname", side_name, fixed = TRUE), ") OR ", gsub("@col", "pname", side_name, fixed = TRUE), "
            OR procedure_source_value LIKE '%-LT' OR procedure_source_value LIKE '%-RT' OR procedure_source_value LIKE '%-50'
            OR procedure_source_value LIKE '% LT' OR procedure_source_value LIKE '% RT' THEN 1 ELSE 0 END) AS n_any_side
FROM pr")
    r <- q(sql, dsc = paste(c(cs$desc, 0), collapse = ","), ex = paste(c(cs$exact, 0), collapse = ","), datecond = dc)
    rows[[s]] <- cbind(measure = s, r)
  }
  res <- do.call(rbind, rows)
  # Index-side inference from diagnoses: patients with a side-bearing diagnosis near the index, and with exactly one side named.
  dx <- q(paste0("
WITH pop AS (SELECT subject_id AS person_id, MIN(cohort_start_date) AS idx FROM @work.@cohort WHERE cohort_definition_id IN (@ids) GROUP BY subject_id),
d AS (
  SELECT p.person_id,
         MAX(CASE WHEN lower(c.concept_name) LIKE '%left%'  THEN 1 ELSE 0 END) AS has_l,
         MAX(CASE WHEN lower(c.concept_name) LIKE '%right%' THEN 1 ELSE 0 END) AS has_r,
         MAX(CASE WHEN lower(c.concept_name) LIKE '%bilateral%' THEN 1 ELSE 0 END) AS has_b
    FROM pop p JOIN @cdm.condition_occurrence o ON o.person_id = p.person_id
         AND o.condition_start_date BETWEEN DATEADD(day, -30, p.idx) AND DATEADD(day, 7, p.idx)
    JOIN @cdm.concept c ON c.concept_id = o.condition_concept_id GROUP BY p.person_id)
SELECT (SELECT COUNT(*) FROM pop) AS n_patients,
       SUM(CASE WHEN has_l = 1 OR has_r = 1 OR has_b = 1 THEN 1 ELSE 0 END) AS n_dx_names_side,
       SUM(CASE WHEN has_l + has_r = 1 AND has_b = 0 THEN 1 ELSE 0 END) AS n_dx_exactly_one_side
FROM d"))
  dx <- cbind(measure = "index_side_from_diagnoses", n_rows = NA, dx)
  out <- merge(res, dx, all = TRUE, sort = FALSE)
  # Suppress small counts (the study's -minCellCount sentinel); zeros stay zeros.
  for (cn in setdiff(names(out), "measure")) { v <- out[[cn]]; out[[cn]] <- ifelse(!is.na(v) & v > 0 & v < minCellCount, -minCellCount, v) }
  dir.create(file.path(output_dir, "report_inputs"), recursive = TRUE, showWarnings = FALSE)
  write.csv(out, file.path(output_dir, "report_inputs", "agg_laterality_diagnostic.csv"), row.names = FALSE)
  message("[laterality] wrote agg_laterality_diagnostic.csv. Decision rule: side on >=90% of outcome rows AND index side inferable for >=90% of patients ",
          "-> filter outcomes by limb in SQL; otherwise abstract laterality (LLM over notes + human-verified sample) or report as a limitation.")
  invisible(out)
}
