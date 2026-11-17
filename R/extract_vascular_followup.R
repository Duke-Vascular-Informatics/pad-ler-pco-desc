# =============================================================================
# R/extract_vascular_followup.R — who followed these patients up: nobody documented, someone else, or vascular surgery
#
# PURPOSE
#   Splits "lost to follow-up" two ways the study team asked for, and extends the same classification to the
#   analyzed patients so the two groups can be compared:
#     (1) LOST BY THE SYSTEM            no documented visit at all after the index procedure
#     (2) LOST BY THE VASCULAR TEAM     documented visits, but none with a vascular surgery provider
#   Mutually exclusive categories per patient, in this order (first that applies):
#     died_within_365d               analyzed patients only: death in the 365 days after the index date
#     no_documented_visit            no visit_occurrence after the index date (within 365 d and inside observation)
#     vascular_surgery_visit         >= 1 visit whose provider's specialty is in `vascularSpecialtyConceptIds`
#     visits_no_vascular_surgery     visits documented, >= 1 with a recorded specialty, none vascular surgery
#     visits_specialty_not_recorded  visits documented but NO visit has a provider specialty (cannot be classified:
#                                    reported separately so a CDM with poor specialty coding does not inflate (2))
#   Populations: `analyzed` (index cohorts 9100301-5) and `excluded_lost` (EXCLUDED cohorts 9100361-5 whose
#   observation ended more than `admin_days` before the CDM's latest observation end). Patients still under
#   observation at the data cut-off are not "lost" and are not split here.
#
# DEFINITIONS AND LIMITS (also stated in the report)
#   * "Documented visit" = a visit_occurrence row starting AFTER the index date, on or before day 365, and inside the
#     patient's observation. Visits on the index date itself are the index encounter and are not counted. A visit
#     starting on day 1+ may still be part of the index stay (depends on the site's visit rollup).
#   * "Vascular surgery provider" = visit_occurrence.provider_id -> provider.specialty_concept_id in the vascular
#     surgery set (catalog entry provider_specialty_vascular_surgery: 38004496, Medicare Specialty "Vascular
#     Surgery", [vocab query] 2026-08-19). Only that concept is used; vascular surgeons coded under another
#     specialty vocabulary or a generic "Surgery" concept would be missed, and category 3 undercounted.
#   * Care outside the CDM is invisible: (1) means no DOCUMENTED follow-up, not no follow-up.
#
# PRIVACY: aggregated inside SQL Server; no person-level rows reach R. Small cells use the -minCellCount sentinel with
# complementary suppression (if exactly one category of a population is suppressed, the smallest published one is too).
#
# OUTPUT  <output_dir>/report_inputs/agg_followup_vascular.csv
#         cohort_id (index cohort id), population, category, n_subjects, vascular_specialty_concept_ids
# =============================================================================

#' @param indexIds Index cohort ids (analyzed). @param excludedIds Their EXCLUDED counterparts (id + 60).
#' @param vascularSpecialtyConceptIds provider.specialty_concept_id values counted as vascular surgery.
extract_vascular_followup <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable,
                                      indexIds, excludedIds, vascularSpecialtyConceptIds = 38004496,
                                      output_dir = "output", minCellCount = 5L, admin_days = 30L) {
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)
  sql <- "
WITH mx AS (SELECT MAX(observation_period_end_date) AS data_end FROM @cdm.observation_period),
pop AS (
  SELECT CASE WHEN c.cohort_definition_id IN (@excluded_ids) THEN c.cohort_definition_id - 60 ELSE c.cohort_definition_id END AS cohort_id,
         c.cohort_definition_id AS src_id, c.subject_id, c.cohort_start_date AS idx,
         op.observation_period_end_date AS obs_end, mx.data_end
    FROM @work.@cohort c
    JOIN @cdm.observation_period op
      ON op.person_id = c.subject_id AND op.observation_period_start_date <= c.cohort_start_date
     AND op.observation_period_end_date >= c.cohort_start_date
   CROSS JOIN mx
   WHERE c.cohort_definition_id IN (@index_ids) OR c.cohort_definition_id IN (@excluded_ids)),
agg AS (
  SELECT p.src_id, p.subject_id,
         COUNT(v.visit_occurrence_id) AS n_visits,
         SUM(CASE WHEN pr.specialty_concept_id IS NOT NULL AND pr.specialty_concept_id <> 0 THEN 1 ELSE 0 END) AS n_spec_known,
         SUM(CASE WHEN pr.specialty_concept_id IN (@vascular_ids) THEN 1 ELSE 0 END) AS n_vasc
    FROM pop p
    LEFT JOIN @cdm.visit_occurrence v
      ON v.person_id = p.subject_id AND v.visit_start_date > p.idx
     AND v.visit_start_date <= DATEADD(day, 365, p.idx) AND v.visit_start_date <= p.obs_end
    LEFT JOIN @cdm.provider pr ON pr.provider_id = v.provider_id
   GROUP BY p.src_id, p.subject_id),
dth AS (SELECT person_id, MIN(death_date) AS dd FROM @cdm.death GROUP BY person_id)
SELECT p.cohort_id,
       CASE WHEN p.src_id IN (@index_ids) THEN 'analyzed'
            WHEN DATEDIFF(day, p.obs_end, p.data_end) <= @admin_days THEN 'excluded_administrative_cutoff'
            ELSE 'excluded_lost' END AS population,
       CASE WHEN p.src_id IN (@index_ids) AND d.dd >= p.idx AND d.dd <= DATEADD(day, 365, p.idx) THEN 'died_within_365d'
            WHEN a.n_visits = 0 THEN 'no_documented_visit'
            WHEN a.n_vasc > 0 THEN 'vascular_surgery_visit'
            WHEN a.n_spec_known > 0 THEN 'visits_no_vascular_surgery'
            ELSE 'visits_specialty_not_recorded' END AS category,
       COUNT(DISTINCT p.subject_id) AS n_subjects
  FROM pop p
  JOIN agg a ON a.src_id = p.src_id AND a.subject_id = p.subject_id
  LEFT JOIN dth d ON d.person_id = p.subject_id
 GROUP BY p.cohort_id,
       CASE WHEN p.src_id IN (@index_ids) THEN 'analyzed'
            WHEN DATEDIFF(day, p.obs_end, p.data_end) <= @admin_days THEN 'excluded_administrative_cutoff'
            ELSE 'excluded_lost' END,
       CASE WHEN p.src_id IN (@index_ids) AND d.dd >= p.idx AND d.dd <= DATEADD(day, 365, p.idx) THEN 'died_within_365d'
            WHEN a.n_visits = 0 THEN 'no_documented_visit'
            WHEN a.n_vasc > 0 THEN 'vascular_surgery_visit'
            WHEN a.n_spec_known > 0 THEN 'visits_no_vascular_surgery'
            ELSE 'visits_specialty_not_recorded' END
 ORDER BY 1, 2, 3;"
  res <- DatabaseConnector::querySql(conn, SqlRender::translate(SqlRender::render(sql,
    cdm = cdmDatabaseSchema, work = workDatabaseSchema, cohort = cohortTable,
    index_ids = paste(indexIds, collapse = ","), excluded_ids = paste(excludedIds, collapse = ","),
    vascular_ids = paste(vascularSpecialtyConceptIds, collapse = ","), admin_days = as.integer(admin_days)),
    targetDialect = "sql server"))
  names(res) <- tolower(names(res))
  # Patients still under observation at the data cut-off are not lost; they are not split here (the report takes their
  # total from the excluded follow-up summary).
  res <- res[res$population != "excluded_administrative_cutoff", , drop = FALSE]
  res$n_subjects <- as.integer(res$n_subjects)

  # Primary + complementary suppression within each (cohort, population): the categories add up to a total published
  # elsewhere, so a single suppressed category would be recoverable by subtraction.
  for (key in unique(paste(res$cohort_id, res$population))) {
    k <- which(paste(res$cohort_id, res$population) == key)
    sup <- res$n_subjects[k] < minCellCount
    if (sum(sup) == 1L && any(!sup)) {
      pub <- k[!sup]
      sup[match(pub[which.min(res$n_subjects[pub])], k)] <- TRUE
    }
    res$n_subjects[k] <- ifelse(sup, -as.integer(minCellCount), res$n_subjects[k])
  }
  res$vascular_specialty_concept_ids <- paste(vascularSpecialtyConceptIds, collapse = ";")

  out <- file.path(output_dir, "report_inputs")
  dir.create(out, recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(res, file.path(out, "agg_followup_vascular.csv"), row.names = FALSE)
  message("[vascular follow-up] Wrote ", file.path(out, "agg_followup_vascular.csv"))
  invisible(res)
}
