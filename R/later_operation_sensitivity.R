################################################################################
# R/later_operation_sensitivity.R
#
# PURPOSE
#   Sensitivity analysis for the wound complications. Every complication in the follow-up
#   window counts, also after a later operation: infection after a reoperation on the same
#   bypass is far more likely than infection from an unrelated operation (study lead,
#   2026-12-31). This file counts how many patients have the complication ONLY after a
#   later major operation, so a reader can see how much that choice matters.
#
# METHOD
#   For each study patient: the first later major operation after the index date, and the
#   first complication in the follow-up window. "Only after" means the first complication
#   is dated after that operation; the same day or earlier is not "after". The counts come
#   from the outcome cohorts themselves, so n_events equals the study's own result.
#
# INPUTS   The cohort table after CohortGenerator has run; the CDM;
#          inst/reference/later_operation_concept_ids.csv (copy of
#          phenotype_library/later_major_operation/concept_ids.csv in the workspace).
# OUTPUT   agg_later_operation_sensitivity.csv: outcome, n_target, n_events (the result),
#          n_only_after, n_excluding (the result without them). Aggregate; small counts are hidden.
#
# KEEP IN SYNC: pad-oler-ssi-prog/R and pad-ler-pco-desc/R hold the same file.
################################################################################

#' @param conn Open connection. @param cdm_schema,cohort_schema Schemas ("database.schema" or "schema").
#' @param outcomes Named integer vector: label = outcome cohort id.
#' @param first_day,last_day Follow-up window, in days after the index date.
#' @param prepare_sql Turns a rendered query into the SQL to run. A study can pass its own to read
#'   temporary copies of the tables (pad-oler-ssi-prog: R/report_session.R).
#' @return data.frame, UNSUPPRESSED. Keep in memory only.
count_later_operation_sensitivity <- function(conn, cdm_schema, cohort_schema, cohort_table, target_id, outcomes, first_day, last_day,
                                              concept_file = file.path("inst", "reference", "later_operation_concept_ids.csv"),
                                              prepare_sql = function(sql) SqlRender::translate(sql, targetDialect = "sql server")) {
  s <- utils::read.csv(concept_file)
  # Descendants are expanded in the database: the ICD-10-PCS groups hold about 10,000 codes.
  member <- function(excluded) {
    x <- s[s$is_excluded == excluded, ]; a <- x$concept_id[x$include_descendants]
    paste0("(p.procedure_concept_id IN (", paste(x$concept_id, collapse = ","), ")", if (length(a) > 0) paste0(
      " OR p.procedure_concept_id IN (SELECT descendant_concept_id FROM @cdm_schema.concept_ancestor WHERE ancestor_concept_id IN (",
      paste(a, collapse = ","), "))"), ")")
  }
  sql <- SqlRender::render(paste0(
    "WITH target AS (
       SELECT subject_id, cohort_start_date FROM @cohort_schema.@cohort_table WHERE cohort_definition_id = @target_id
     ), later AS (      -- first later major operation, from the day after the index date
       SELECT t.subject_id, t.cohort_start_date, MIN(CAST(p.procedure_date AS DATE)) AS later_date
       FROM target t
       INNER JOIN @cdm_schema.procedure_occurrence p ON p.person_id = t.subject_id AND p.procedure_date >= DATEADD(DAY, 1, t.cohort_start_date)
         AND p.procedure_date < DATEADD(DAY, @last_day, t.cohort_start_date)   -- a complication in the window can only follow these
       WHERE ", member(FALSE), " AND NOT ", member(TRUE), "
       GROUP BY t.subject_id, t.cohort_start_date
     ), event AS (      -- first complication in the follow-up window
       SELECT t.subject_id, t.cohort_start_date, o.cohort_definition_id, MIN(o.cohort_start_date) AS event_date
       FROM target t
       INNER JOIN @cohort_schema.@cohort_table o ON o.subject_id = t.subject_id AND o.cohort_definition_id IN (@outcome_ids)
         AND o.cohort_start_date BETWEEN DATEADD(DAY, @first_day, t.cohort_start_date) AND DATEADD(DAY, @last_day, t.cohort_start_date)
       GROUP BY t.subject_id, t.cohort_start_date, o.cohort_definition_id
     )
     SELECT e.cohort_definition_id, COUNT(*) AS n_events, SUM(CASE WHEN l.later_date < e.event_date THEN 1 ELSE 0 END) AS n_only_after,
            (SELECT COUNT(*) FROM target) AS n_target
     FROM event e LEFT JOIN later l ON l.subject_id = e.subject_id AND l.cohort_start_date = e.cohort_start_date
     GROUP BY e.cohort_definition_id"),
    cdm_schema = cdm_schema, cohort_schema = cohort_schema, cohort_table = cohort_table, target_id = target_id,
    outcome_ids = outcomes, first_day = first_day, last_day = last_day)
  r <- DatabaseConnector::querySql(conn, prepare_sql(sql)); names(r) <- tolower(names(r))
  # An outcome nobody has returns no row. It still gets a line, with zeros.
  n_target <- if (nrow(r) > 0) r$n_target[1] else DatabaseConnector::querySql(conn, prepare_sql(SqlRender::render(
    "SELECT COUNT(*) FROM @cohort_schema.@cohort_table WHERE cohort_definition_id = @target_id",
    cohort_schema = cohort_schema, cohort_table = cohort_table, target_id = target_id)))[[1]]
  i <- match(outcomes, r$cohort_definition_id); zero <- function(x) as.integer(ifelse(is.na(x), 0, x))
  d <- data.frame(outcome = names(outcomes), n_target = as.integer(n_target), n_events = zero(r$n_events[i]), n_only_after = zero(r$n_only_after[i]),
                  stringsAsFactors = FALSE)
  d$n_excluding <- d$n_events - d$n_only_after
  d
}

#' Hide small counts. n_events is printed elsewhere, so a small part hides both parts.
suppress_later_operation_sensitivity <- function(d, min_cell_count = 5L) {
  small <- function(x) x > 0 & x < min_cell_count
  hide <- small(d$n_only_after) | small(d$n_excluding) | small(d$n_events)
  d$n_only_after[hide] <- NA; d$n_excluding[hide] <- NA
  d$n_events[small(d$n_events)] <- NA
  d
}

#' Count, hide small counts and write agg_later_operation_sensitivity.csv, one row per outcome and window.
#' @param connect,disconnect How to open and close the connection. @param ... Passed to count_later_operation_sensitivity().
write_later_operation_sensitivity <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable, targetId, outcomes,
                                              windows, output_dir, minCellCount, first_day = 1L,
                                              connect = DatabaseConnector::connect, disconnect = DatabaseConnector::disconnect, ...) {
  conn <- connect(connectionDetails)
  on.exit(disconnect(conn), add = TRUE)
  d <- do.call(rbind, lapply(windows, function(w) cbind(last_day = w, count_later_operation_sensitivity(
    conn, cdmDatabaseSchema, workDatabaseSchema, cohortTable, targetId, outcomes, first_day, w, ...))))
  out <- file.path(output_dir, "report_inputs"); dir.create(out, recursive = TRUE, showWarnings = FALSE)
  # A file from before 2026-12-31 describes the old outcome, which left these patients out.
  unlink(file.path(out, "agg_later_operation_effect.csv"))
  utils::write.csv(suppress_later_operation_sensitivity(d, minCellCount), file.path(out, "agg_later_operation_sensitivity.csv"), row.names = FALSE, na = "NA")
  message("[later operation] Wrote agg_later_operation_sensitivity.csv")
}
