################################################################################
# R/later_operation_effect.R
#
# PURPOSE
#   Count the patients affected by the "later major operation" rule: a wound
#   complication first diagnosed after a later major operation does not count
#   (study lead, 2026-12-30). The rule itself is inside the outcome cohorts; this file
#   only measures what the rule removes, so the report can state it.
#
# METHOD
#   Without the rule: patients with a diagnosis that meets the cohort's own condition
#   criteria (read from inst/cohorts/<id>.json) in the follow-up window. With the rule:
#   patients in the outcome cohort in the same window. Removed = the first minus the second.
#
# INPUTS   The cohort table after CohortGenerator has run; the CDM; inst/cohorts/*.json.
# OUTPUT   agg_later_operation_effect.csv: outcome, n_target, n_without_rule, n_counted,
#          n_removed. Aggregate; small counts are hidden.
#
# KEEP IN SYNC: pad-oler-ssi-prog/R and pad-ler-pco-desc/R hold the same file.
################################################################################

#' @param conn Open connection. @param cdm_schema,cohort_schema Schemas ("database.schema" or "schema").
#' @param outcomes Named integer vector: label = outcome cohort id.
#' @param first_day,last_day Follow-up window, in days after the index date.
#' @param prepare_sql Turns a rendered query into the SQL to run. A study can pass its own to read
#'   temporary copies of the tables (pad-oler-ssi-prog: R/report_session.R).
#' @return data.frame, UNSUPPRESSED. Keep in memory only.
count_later_operation_effect <- function(conn, cdm_schema, cohort_schema, cohort_table, target_id, outcomes,
                                         first_day, last_day, cohort_dir = file.path("inst", "cohorts"),
                                         prepare_sql = function(sql) SqlRender::translate(sql, targetDialect = "sql server")) {
  one <- function(label) {
    d <- jsonlite::fromJSON(file.path(cohort_dir, paste0(outcomes[[label]], ".json")), simplifyVector = FALSE)
    members <- function(id) {   # the concepts in one of the cohort's concept sets, as circe resolves them
      s <- Filter(function(s) s$id == id, d$ConceptSets)[[1]]
      CirceR::buildConceptSetQuery(as.character(jsonlite::toJSON(s$expression, auto_unbox = TRUE, null = "null", digits = NA)))
    }
    match <- unlist(lapply(d$PrimaryCriteria$CriteriaList, function(cr) {
      x <- cr$ConditionOccurrence
      if (is.null(x)) return(NULL)                                       # death is not affected by the rule
      c(if (!is.null(x$CodesetId)) sprintf("co.condition_concept_id IN (SELECT concept_id FROM (%s) a)", members(x$CodesetId)),
        if (!is.null(x$ConditionSourceConcept)) sprintf("co.condition_source_concept_id IN (SELECT concept_id FROM (%s) b)", members(x$ConditionSourceConcept)))
    }))
    sql <- SqlRender::render(paste0(
      "SELECT COUNT(*) AS n_target, SUM(raw.hit) AS n_without_rule, SUM(kept.hit) AS n_counted
       FROM @cohort_schema.@cohort_table t
       OUTER APPLY (SELECT COALESCE(MAX(1), 0) AS hit FROM @cdm_schema.condition_occurrence co
                    INNER JOIN @cdm_schema.observation_period op ON op.person_id = co.person_id   -- circe counts events inside observation only
                      AND co.condition_start_date BETWEEN op.observation_period_start_date AND op.observation_period_end_date
                    WHERE co.person_id = t.subject_id
                      AND co.condition_start_date BETWEEN DATEADD(DAY, @first_day, t.cohort_start_date) AND DATEADD(DAY, @last_day, t.cohort_start_date)
                      AND (", paste(match, collapse = " OR "), ")) raw
       OUTER APPLY (SELECT COALESCE(MAX(1), 0) AS hit FROM @cohort_schema.@cohort_table o
                    WHERE o.subject_id = t.subject_id AND o.cohort_definition_id = @outcome_id
                      AND o.cohort_start_date BETWEEN DATEADD(DAY, @first_day, t.cohort_start_date) AND DATEADD(DAY, @last_day, t.cohort_start_date)) kept
       WHERE t.cohort_definition_id = @target_id"),
      cdm_schema = cdm_schema, vocabulary_database_schema = cdm_schema, cohort_schema = cohort_schema, cohort_table = cohort_table,
      target_id = target_id, outcome_id = outcomes[[label]], first_day = first_day, last_day = last_day)
    r <- DatabaseConnector::querySql(conn, prepare_sql(sql))
    names(r) <- tolower(names(r)); r[is.na(r)] <- 0
    data.frame(outcome = label, n_target = as.integer(r$n_target), n_without_rule = as.integer(r$n_without_rule),
               n_counted = as.integer(r$n_counted), n_removed = as.integer(r$n_without_rule - r$n_counted), stringsAsFactors = FALSE)
  }
  do.call(rbind, lapply(names(outcomes), one))
}

#' Hide small counts. The report prints n_counted elsewhere, so a hidden n_removed needs a hidden n_without_rule.
suppress_later_operation_effect <- function(d, min_cell_count = 5L) {
  small <- function(x) x > 0 & x < min_cell_count
  d$n_counted[small(d$n_counted)] <- NA
  hide <- small(d$n_removed) | small(d$n_without_rule)
  d$n_removed[hide] <- NA; d$n_without_rule[hide] <- NA
  d
}

#' connect, disconnect: how to open and close the connection. ...: passed to count_later_operation_effect().
#' Count, hide small counts and write agg_later_operation_effect.csv, one row per outcome and window.
write_later_operation_effect <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable, targetId, outcomes,
                                         windows, output_dir, minCellCount, first_day = 1L,
                                         connect = DatabaseConnector::connect, disconnect = DatabaseConnector::disconnect, ...) {
  conn <- connect(connectionDetails)
  on.exit(disconnect(conn), add = TRUE)
  d <- do.call(rbind, lapply(windows, function(w) cbind(last_day = w, count_later_operation_effect(
    conn, cdmDatabaseSchema, workDatabaseSchema, cohortTable, targetId, outcomes, first_day, w, ...))))
  out <- file.path(output_dir, "report_inputs"); dir.create(out, recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(suppress_later_operation_effect(d, minCellCount), file.path(out, "agg_later_operation_effect.csv"), row.names = FALSE, na = "NA")
  message("[later operation] Wrote agg_later_operation_effect.csv")
}
