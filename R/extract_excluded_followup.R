# =============================================================================
# R/extract_excluded_followup.R — who was excluded for incomplete follow-up, and how much follow-up they had
#
# PURPOSE
#   The index cohorts require >= 365 days of observation after the index date or death within 365 days. The
#   patients that rule removes (alive, observation ended before day 365) are held in the "EXCLUDED" counterpart
#   cohorts (index id + 60: 9100361-9100365). This step describes them, entirely in aggregate:
#     * how many were excluded, per index cohort
#     * their observed follow-up (index date to the end of the observation period containing it), as counts in
#       bins (0-29, 30-89, 90-179, 180-269, 270-364 days) and as percentiles (10/25/50/75/90)
#     * the split that matters for interpretation:
#         administrative_cutoff  observation ended within `admin_days` of the CDM's LATEST observation end
#                                (indexed too recently: still under observation, NOT lost)
#         lost_to_follow_up      observation ended earlier than that (genuinely stopped being observed)
#   Rows come back already aggregated from SQL Server (no person-level rows are pulled into R). No min/max is
#   reported. Any group of fewer than minCellCount patients gets -minCellCount and NA percentiles.
#
# OUTPUTS (<output_dir>/report_inputs/)
#   agg_excluded_followup_bins.csv     cohort_id, group ('all' only), follow_up_days_bin, n_subjects
#   agg_excluded_followup_summary.csv  cohort_id, group, n_subjects, p10_days, p25_days, median_days, p75_days, p90_days,
#                                      administrative_window_days
#   group = all | administrative_cutoff | lost_to_follow_up
# =============================================================================

#' @param connectionDetails DatabaseConnector connection details.
#' @param cdmDatabaseSchema Two-part CDM schema (observation_period lives here).
#' @param workDatabaseSchema Two-part schema holding the cohort table.
#' @param cohortTable Cohort table name.
#' @param excludedIds Excluded-counterpart cohort ids.
#' @param output_dir Study output folder; report_inputs/ is created under it.
#' @param minCellCount Small-cell threshold.
#' @param admin_days A person whose observation ended within this many days of the CDM's latest observation end
#'   is "still under observation at the data cut-off" rather than lost.
extract_excluded_followup <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable,
                                      excludedIds, output_dir = "output", minCellCount = 5L, admin_days = 30L) {
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)

  # Follow-up per excluded patient, kept in SQL: index date -> end of the observation period containing it.
  fu_cte <- "
WITH mx AS (SELECT MAX(observation_period_end_date) AS data_end FROM @cdm.observation_period),
fu0 AS (
  SELECT c.cohort_definition_id AS cohort_id, c.subject_id,
         DATEDIFF(day, c.cohort_start_date, op.observation_period_end_date) AS fu_days,
         CASE WHEN DATEDIFF(day, op.observation_period_end_date, mx.data_end) <= @admin_days
              THEN 'administrative_cutoff' ELSE 'lost_to_follow_up' END AS grp
    FROM @work.@cohort c
    JOIN @cdm.observation_period op
      ON op.person_id = c.subject_id
     AND op.observation_period_start_date <= c.cohort_start_date
     AND op.observation_period_end_date   >= c.cohort_start_date
   CROSS JOIN mx
   WHERE c.cohort_definition_id IN (@ids)),
fu AS (SELECT cohort_id, grp, subject_id, fu_days FROM fu0
       UNION ALL SELECT cohort_id, 'all' AS grp, subject_id, fu_days FROM fu0)"
  render <- function(body) SqlRender::translate(SqlRender::render(paste(fu_cte, body),
    cdm = cdmDatabaseSchema, work = workDatabaseSchema, cohort = cohortTable,
    ids = paste(excludedIds, collapse = ","), admin_days = as.integer(admin_days)), targetDialect = "sql server")

  bins <- DatabaseConnector::querySql(conn, render("
SELECT cohort_id, grp,
       CASE WHEN fu_days < 30 THEN '0-29' WHEN fu_days < 90 THEN '30-89' WHEN fu_days < 180 THEN '90-179'
            WHEN fu_days < 270 THEN '180-269' ELSE '270-364' END AS follow_up_days_bin,
       COUNT(DISTINCT subject_id) AS n_subjects
  FROM fu
 GROUP BY cohort_id, grp,
       CASE WHEN fu_days < 30 THEN '0-29' WHEN fu_days < 90 THEN '30-89' WHEN fu_days < 180 THEN '90-179'
            WHEN fu_days < 270 THEN '180-269' ELSE '270-364' END
 ORDER BY cohort_id, grp, follow_up_days_bin;"))
  summ <- DatabaseConnector::querySql(conn, render("
SELECT DISTINCT cohort_id, grp, COUNT(*) OVER (PARTITION BY cohort_id, grp) AS n_subjects,
       PERCENTILE_CONT(0.10) WITHIN GROUP (ORDER BY fu_days) OVER (PARTITION BY cohort_id, grp) AS p10_days,
       PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY fu_days) OVER (PARTITION BY cohort_id, grp) AS p25_days,
       PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY fu_days) OVER (PARTITION BY cohort_id, grp) AS median_days,
       PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY fu_days) OVER (PARTITION BY cohort_id, grp) AS p75_days,
       PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY fu_days) OVER (PARTITION BY cohort_id, grp) AS p90_days
  FROM fu ORDER BY cohort_id, grp;"))
  names(bins) <- tolower(names(bins)); names(summ) <- tolower(names(summ))
  if (nrow(summ) == 0L) {
    stop("[excluded follow-up] No rows for cohort id(s) ", paste(excludedIds, collapse = ", "), " in ", workDatabaseSchema, ".", cohortTable,
         ". Either no patient was excluded for incomplete follow-up, or the analysis specification predates these cohorts - ",
         "rebuild it (Rscript CreateStrategusAnalysisSpecification.R) and re-run Strategus.", call. = FALSE)
  }
  names(bins)[names(bins) == "grp"] <- "group"; names(summ)[names(summ) == "grp"] <- "group"

  # ---- Small-cell suppression, INCLUDING complementary suppression -------------------------------------
  # Primary rule: a count under minCellCount becomes -minCellCount (the sentinel Strategus uses) and a group that
  # small loses its percentiles. Primary suppression alone is not enough here, because these counts add up:
  #   * the follow-up bins add to the cohort's excluded total, so ONE suppressed bin is recoverable by subtraction
  #     -> when exactly one bin is suppressed, the smallest remaining published bin is suppressed too;
  #   * administrative_cutoff + lost_to_follow_up add to 'all' -> when exactly one of the two is suppressed, the
  #     other is suppressed as well (otherwise 'all' minus the published one reveals it).
  # Per-group (administrative / lost) bins are NOT exported at all: with 'all' published they would be recoverable.
  # What cannot be protected here: differencing against other published numbers (e.g. cohort counts for the index
  # types that add up to 'all'), which Strategus's own cohort_count output also allows.
  bins <- bins[bins$group == "all", , drop = FALSE]
  bins$n_subjects <- as.integer(bins$n_subjects)
  for (cid in unique(bins$cohort_id)) {
    k <- which(bins$cohort_id == cid)
    sup <- bins$n_subjects[k] < minCellCount
    if (sum(sup) == 1L && any(!sup)) {
      pub <- k[!sup]
      sup[match(pub[which.min(bins$n_subjects[pub])], k)] <- TRUE
    }
    bins$n_subjects[k] <- ifelse(sup, -as.integer(minCellCount), bins$n_subjects[k])
  }
  summ$n_subjects <- as.integer(summ$n_subjects)
  small <- summ$n_subjects < minCellCount
  for (cid in unique(summ$cohort_id)) {
    a <- which(summ$cohort_id == cid & summ$group == "administrative_cutoff")
    l <- which(summ$cohort_id == cid & summ$group == "lost_to_follow_up")
    if (length(a) && length(l) && xor(small[a], small[l])) { small[a] <- TRUE; small[l] <- TRUE }
  }
  pcols <- c("p10_days", "p25_days", "median_days", "p75_days", "p90_days")
  summ[small, pcols] <- NA
  summ$n_subjects <- ifelse(small, -as.integer(minCellCount), summ$n_subjects)
  summ$administrative_window_days <- as.integer(admin_days)

  out <- file.path(output_dir, "report_inputs")
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(bins, file.path(out, "agg_excluded_followup_bins.csv"), row.names = FALSE, na = "")
  utils::write.csv(summ, file.path(out, "agg_excluded_followup_summary.csv"), row.names = FALSE, na = "")
  message("[excluded follow-up] Wrote agg_excluded_followup_bins.csv and agg_excluded_followup_summary.csv to ", out)
  invisible(list(bins = bins, summary = summ))
}
