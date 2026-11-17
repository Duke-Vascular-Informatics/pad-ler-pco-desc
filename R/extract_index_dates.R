# =============================================================================
# R/extract_index_dates.R — first/last index-procedure date per index cohort
#
# PURPOSE
#   Strategus does not export the date range of the cohorts it builds, but the study period must be stated
#   explicitly in the report (Methods and Supplemental Table S1). This is the ONE small aggregate query in
#   the analysis: for each index cohort, the number of patients and the earliest and latest cohort_start_date
#   (= index procedure date) from the cohort table Strategus just wrote. Nothing else is read.
#
# PRIVACY NOTE
#   A minimum or maximum date is one patient's procedure date. It is the standard way to state a study period,
#   but it is a date tied to an individual record, so Duke's data-egress review should approve it (it is listed in
#   the reviewer manifest). A cohort with fewer than minCellCount patients gets NA dates and a -minCellCount
#   count (the same sentinel Strategus uses). To report month precision instead, set round_to_month = TRUE.
#
# OUTPUT  <output_dir>/report_inputs/agg_index_dates.csv: cohort_id, n_subjects, first_index_date, last_index_date
# =============================================================================

#' @param connectionDetails DatabaseConnector connection details (same as Strategus used).
#' @param workDatabaseSchema Schema holding the cohort table (two-part database.schema, as for Strategus).
#' @param cohortTable Cohort table name.
#' @param cohortIds Index cohort ids to summarise.
#' @param output_dir Study output folder; report_inputs/ is created under it.
#' @param minCellCount Small-cell threshold.
#' @param round_to_month If TRUE report the first/last day of the month instead of the exact date.
#' @return Invisibly, the data.frame written.
extract_index_dates <- function(connectionDetails, workDatabaseSchema, cohortTable, cohortIds,
                                output_dir = "output", minCellCount = 5L, round_to_month = FALSE) {
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)
  sql <- SqlRender::render(
    "SELECT cohort_definition_id AS cohort_id, COUNT(DISTINCT subject_id) AS n_subjects,
            MIN(cohort_start_date) AS first_index_date, MAX(cohort_start_date) AS last_index_date
       FROM @schema.@table WHERE cohort_definition_id IN (@ids) GROUP BY cohort_definition_id ORDER BY cohort_definition_id;",
    schema = workDatabaseSchema, table = cohortTable, ids = paste(cohortIds, collapse = ","))
  res <- DatabaseConnector::querySql(conn, SqlRender::translate(sql, targetDialect = "sql server"))
  names(res) <- tolower(names(res))
  res$first_index_date <- as.Date(res$first_index_date)
  res$last_index_date  <- as.Date(res$last_index_date)
  if (round_to_month) {
    res$first_index_date <- as.Date(format(res$first_index_date, "%Y-%m-01"))
    res$last_index_date  <- as.Date(format(res$last_index_date,  "%Y-%m-01"))
  }
  small <- res$n_subjects < minCellCount
  res$first_index_date[small] <- NA
  res$last_index_date[small]  <- NA
  res$n_subjects[small] <- -as.integer(minCellCount)
  out <- file.path(output_dir, "report_inputs")
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(res, file.path(out, "agg_index_dates.csv"), row.names = FALSE, na = "")
  message("[index dates] Wrote ", file.path(out, "agg_index_dates.csv"))
  invisible(res)
}
