# =============================================================================
# R/generate_death_cohorts.R — replace the placeholder death cohorts with the hand-authored ones (circe escape hatch)
#
# WHY
#   Death is recorded from outside the EHR encounter stream, and on Duke about half of the deaths within a year of the index LER
#   fall AFTER the patient's last observation period ends. A circe cohort needs its entry event inside an observation period, so the
#   circe death cohort 9100310 (and the 13 "outcome or death" composites 9100341-9100353) silently miss those deaths and the
#   cohort-based comparison tables understate mortality. The authoritative definitions are hand-authored SQL that reads the death
#   table directly (inst/sql/sql_server/<id>.sql, sentinel DEATH_FROM_DEATH_TABLE).
#
# WHEN (IMPORTANT)
#   Strategus never reads the .sql files: CohortGeneratorModule re-renders SQL from the JSON placeholder at execution time. And
#   CohortIncidence/Characterization run INSIDE Strategus::execute(). So the study runs in TWO STAGES:
#     stage 1  Strategus::execute() with the CohortGeneratorModule only  (generates every cohort, placeholders included)
#     --       THIS FUNCTION replaces cohort 9100310 and the composites in the cohort table (DELETE then INSERT), asserts it worked,
#              and patches the placeholder counts in cg_cohort_count.csv
#     stage 2  Strategus::execute() with all other modules, which read the corrected cohort table
#   Order inside this function: 9100310 first (the composites read it), then the composites.
#
# BEHAVIOURAL ASSERTIONS (a placeholder would fail them; "row count > 0" would not)
#   * cohort 9100310 has exactly one row per study patient with a death date (direct count from the death table) and at least as many
#     rows as the placeholder it replaced, counted for study patients only (the circe placeholder covers the whole CDM);
#   * every composite's distinct persons equal the distinct persons of (its outcome cohort UNION cohort 9100310) among study patients.
#
# IRB scope: only patients in the study's own index cohorts are written.
# =============================================================================

DEATH_COHORT_ID      <- 9100310L
DEATH_COMPOSITE_IDS  <- 9100341L:9100353L            # outcome id (9100311:9100323) + 30
DEATH_SENTINEL       <- "DEATH_FROM_DEATH_TABLE"
STUDY_POP_COHORT_IDS <- c(9100301L:9100305L, 9100361L:9100365L)   # eligible patients (analysed + excluded for follow-up)

#' @param resultsFolder Strategus results folder (contains CohortGeneratorModule/cg_cohort_count.csv) whose placeholder counts for the
#'   replaced cohorts are corrected. NULL skips the patch.
generate_death_cohorts <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable,
                                   resultsFolder = NULL, minCellCount = 5L) {
  ids <- c(DEATH_COHORT_ID, DEATH_COMPOSITE_IDS)
  sql_path <- function(id) file.path("inst", "sql", "sql_server", paste0(id, ".sql"))
  for (id in ids) {                                  # Guard 1 (sentinel) at run time too
    if (!file.exists(sql_path(id))) stop("*** ", sql_path(id), " missing: hand-authored, restore from git. ***")
    txt <- readLines(sql_path(id), warn = FALSE)
    if (!any(grepl(DEATH_SENTINEL, txt, fixed = TRUE))) stop("*** ", sql_path(id), " lost its ", DEATH_SENTINEL, " logic (overwritten by a CirceR re-render?). ***")
    if (any(grepl("@outcome_cohort_id", txt, fixed = TRUE))) stop("*** ", sql_path(id), " references @outcome_cohort_id; CohortGenerator supplies @target_cohort_id. ***")
  }
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)
  tbl <- paste0(workDatabaseSchema, ".", cohortTable)
  one <- function(sql) { r <- DatabaseConnector::querySql(conn, SqlRender::translate(sql, "sql server")); as.numeric(r[[1]][1]) }
  rows_of <- function(id) one(sprintf("SELECT COUNT(*) AS n FROM %s WHERE cohort_definition_id = %d;", tbl, id))
  persons_of <- function(id) one(sprintf("SELECT COUNT(DISTINCT subject_id) AS n FROM %s WHERE cohort_definition_id = %d;", tbl, id))
  apply_one <- function(id) {
    sql <- SqlRender::render(paste(readLines(sql_path(id), warn = FALSE), collapse = "\n"), cdm_database_schema = cdmDatabaseSchema,
                             target_database_schema = workDatabaseSchema, target_cohort_table = cohortTable, target_cohort_id = id)
    DatabaseConnector::executeSql(conn, SqlRender::translate(sql, "sql server"), progressBar = FALSE, reportOverallTime = FALSE)
  }
  pop_ids <- paste(STUDY_POP_COHORT_IDS, collapse = ",")
  pop_sql <- sprintf("SELECT subject_id FROM %s WHERE cohort_definition_id IN (%s)", tbl, pop_ids)

  # ---- 9100310 ----------------------------------------------------------------------------------------------
  # The circe placeholder covers the WHOLE CDM; compare like with like: its rows for study patients only.
  placeholder_rows <- one(sprintf("SELECT COUNT(*) AS n FROM %s WHERE cohort_definition_id = %d AND subject_id IN (%s);", tbl, DEATH_COHORT_ID, pop_sql))
  apply_one(DEATH_COHORT_ID)
  real_rows <- rows_of(DEATH_COHORT_ID)
  direct <- one(sprintf("SELECT COUNT(DISTINCT d.person_id) AS n FROM %s.death d WHERE d.death_date IS NOT NULL AND d.person_id IN (%s);", cdmDatabaseSchema, pop_sql))
  if (real_rows != direct) stop("*** Cohort ", DEATH_COHORT_ID, " has ", real_rows, " rows but the death table has ", direct, " study patients with a death date. The hand-authored SQL did not take effect. ***")
  if (real_rows < placeholder_rows) stop("*** Cohort ", DEATH_COHORT_ID, ": ", real_rows, " rows is fewer than the placeholder's ", placeholder_rows, ". ***")
  message("[death cohorts] ", DEATH_COHORT_ID, ": ", real_rows, " study patients with a recorded death (placeholder had ", placeholder_rows,
          "; ", real_rows - placeholder_rows, " deaths recovered from outside observation periods) - OK")

  # ---- composites ---------------------------------------------------------------------------------------------
  for (cid in DEATH_COMPOSITE_IDS) {
    base <- cid - 30L
    apply_one(cid)
    got <- persons_of(cid)
    expect <- one(sprintf("SELECT COUNT(DISTINCT subject_id) AS n FROM %s WHERE cohort_definition_id IN (%d, %d) AND subject_id IN (%s);", tbl, base, DEATH_COHORT_ID, pop_sql))
    if (got != expect) stop("*** Composite ", cid, " has ", got, " persons; expected ", expect, " (outcome ", base, " union death). ***")
  }
  message("[death cohorts] ", length(DEATH_COMPOSITE_IDS), " composites rebuilt from the death table - OK")

  # ---- correct the placeholder counts Strategus already wrote ----------------------------------------------------
  if (!is.null(resultsFolder)) {
    f <- file.path(resultsFolder, "CohortGeneratorModule", "cg_cohort_count.csv")
    if (file.exists(f)) {
      cc <- utils::read.csv(f, stringsAsFactors = FALSE)
      for (id in ids) {
        i <- which(cc$cohort_id == id); if (!length(i)) next
        e <- rows_of(id); s <- persons_of(id)
        cc$cohort_entries[i]  <- if (e > 0 && e < minCellCount) -minCellCount else e
        cc$cohort_subjects[i] <- if (s > 0 && s < minCellCount) -minCellCount else s
      }
      utils::write.csv(cc, f, row.names = FALSE)
      message("[death cohorts] corrected the counts of ", length(ids), " cohorts in ", f)
    }
  }
  invisible(TRUE)
}
