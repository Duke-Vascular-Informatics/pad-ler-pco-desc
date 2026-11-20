# =============================================================================
# R/extract_prior_observation.R — how much observation preceded the index procedure (patients "known to the system")
#
# PURPOSE
#   The index cohorts no longer require prior observation (study team, 2026-11-17: include patients who are new to the
#   system and are taken to the OR on the day of presentation). This small aggregate query reports how many analyzed
#   patients fall in each band of prior observation, so the report can say how large that group is and readers can judge
#   how under-recorded baseline history is. Band 0 = the index date is the first day of the observation period.
#
# DEFINITION AND LIMITS
#   prior observation (days) = index date - start of the observation period that contains the index date. It measures how
#   long the CDM has observed the patient, which is a proxy for "known to the system": a patient can have a long
#   observation period without clinical encounters, and data from before the period (outside the source) is invisible.
#
# PRIVACY: aggregated in SQL Server (one row per cohort x band); no person-level rows reach R. Counts below minCellCount
#   use the -minCellCount sentinel with complementary suppression (the bands add up to the cohort total published
#   elsewhere, so a single suppressed band would be recoverable by subtraction).
#
# OUTPUT  <output_dir>/report_inputs/agg_prior_observation.csv: cohort_id, band, n_subjects
# =============================================================================

#' @param indexIds Index cohort ids (analyzed patients).
extract_prior_observation <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable, indexIds,
                                      output_dir = "output", minCellCount = 5L) {
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)
  sql <- "
WITH pri AS (
  SELECT c.cohort_definition_id AS cohort_id, c.subject_id,
         DATEDIFF(day, MAX(op.observation_period_start_date), c.cohort_start_date) AS prior_days
    FROM @work.@cohort c
    JOIN @cdm.observation_period op
      ON op.person_id = c.subject_id AND op.observation_period_start_date <= c.cohort_start_date
     AND op.observation_period_end_date >= c.cohort_start_date
   WHERE c.cohort_definition_id IN (@index_ids)
   GROUP BY c.cohort_definition_id, c.subject_id, c.cohort_start_date)
SELECT cohort_id,
       CASE WHEN prior_days <= 0 THEN '0 (index date is the first day of observation)'
            WHEN prior_days < 30 THEN '1-29'
            WHEN prior_days < 90 THEN '30-89'
            WHEN prior_days < 180 THEN '90-179'
            WHEN prior_days < 365 THEN '180-364'
            ELSE '365 or more' END AS band,
       COUNT(DISTINCT subject_id) AS n_subjects
  FROM pri
 GROUP BY cohort_id,
       CASE WHEN prior_days <= 0 THEN '0 (index date is the first day of observation)'
            WHEN prior_days < 30 THEN '1-29'
            WHEN prior_days < 90 THEN '30-89'
            WHEN prior_days < 180 THEN '90-179'
            WHEN prior_days < 365 THEN '180-364'
            ELSE '365 or more' END
 ORDER BY 1, 2;"
  res <- DatabaseConnector::querySql(conn, SqlRender::translate(SqlRender::render(sql,
    cdm = cdmDatabaseSchema, work = workDatabaseSchema, cohort = cohortTable,
    index_ids = paste(indexIds, collapse = ",")), targetDialect = "sql server"))
  names(res) <- tolower(names(res))
  res$n_subjects <- as.integer(res$n_subjects)

  # Primary + complementary suppression within each cohort.
  for (id in unique(res$cohort_id)) {
    k <- which(res$cohort_id == id)
    sup <- res$n_subjects[k] < minCellCount
    if (sum(sup) == 1L && any(!sup)) {
      pub <- k[!sup]
      sup[match(pub[which.min(res$n_subjects[pub])], k)] <- TRUE
    }
    res$n_subjects[k] <- ifelse(sup, -as.integer(minCellCount), res$n_subjects[k])
  }
  out <- file.path(output_dir, "report_inputs")
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(res, file.path(out, "agg_prior_observation.csv"), row.names = FALSE)
  message("[prior observation] Wrote ", file.path(out, "agg_prior_observation.csv"))
  invisible(res)
}
