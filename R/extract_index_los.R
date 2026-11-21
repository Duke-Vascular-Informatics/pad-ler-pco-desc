# =============================================================================
# R/extract_index_los.R — length of stay of the index hospitalization (perioperative outcome)
#
# PURPOSE
#   Reports how long patients stayed in hospital around the index revascularization, by index procedure type, as a perioperative outcome next to the
#   30-day complication rates. Aggregated INSIDE SQL Server; no person-level rows reach R. IRB scope (Pro00119168): only study patients are read.
#
# DEFINITIONS (stated in the report)
#   population   all eligible CLTI first-LER patients: index cohorts 9100302-5 (analysed) plus their excluded counterparts 9100362-5 (excluded for
#                incomplete follow-up). Length of stay needs no follow-up, so both groups are included.
#   index stay   the inpatient visit(s) (visit_concept_id 9201 'Inpatient Visit': [DVI] Inpatient Visit set, catalog `inpatient_visit`, verified; the same
#                definition as the readmission outcome 9100320) whose dates CONTAIN the index date (start <= index <= end). If several overlap the index
#                date they are merged into one stay (earliest admission to latest discharge).
#   LOS          days from admission to discharge (DATEDIFF of dates; a same-day stay is 0 days). A visit with no end date is treated as ending the day it
#                started. Patients with NO inpatient visit around the index date (e.g. same-day endovascular procedures, or an index done outside an
#                inpatient visit record) have no stay and are counted separately, not as 0 days.
#   post-procedure LOS   days from the index procedure date to discharge.
#   Not censored for death: an in-hospital death ends the stay (so mortality shortens the stay). Dependent on the site's visit roll-up: a transfer or
#   split admission recorded as separate visits is only merged if the visits overlap or nest.
#
# NON-HOME DISCHARGE (added 2026-11-21): the discharge disposition of the index hospitalization, ported from the verified pad-amp-nhd-val definition
#   (inst/sql/sql_server/9100001.sql there; Iannuzzi 2020). The discharging visit = the inpatient visit containing the index date with the latest
#   end date. KNOWN disposition = discharged_to_concept_id non-null, non-zero and a valid named concept (not 'No matching concept' / 'Unknown concept').
#   HOME = concept in the home set (UB04 'Pt dis status' codes 01 and 06, CMS Place of Service Home 8536, and their 'Maps to' targets) OR a home
#   source value (01, 06, HO, HH, HM, AM, HOME; the source value wins over a conflicting concept). NON-HOME = known and not home (so it includes
#   in-hospital death). EXPIRED = UB04 codes 20, 40, 41, 42 (or their 'Maps to' targets / source values). Unknown disposition is neither home nor non-home.
#   Verified [vocab query 2026-11-21]: UB04 01 = 32210, 06 = 32215, 20 = 32218 (Expired), 40-42 = 32221-32223; 8536 = Home.
# OUTPUT also: agg_index_disposition.csv (group, patients, stays, known disposition, home, non-home, expired, non-home among those discharged alive)
#
# PRIVACY: counts below minCellCount use the -minCellCount sentinel with complementary suppression (a count is also suppressed when its complement
#   within the group is 1-4); percentiles and the mean are given only when at least minCellCount patients have a stay (a percentile is one patient's
#   value, as in agg_excluded_followup_summary.csv). Minimum and maximum are never reported.
#
# OUTPUT  <output_dir>/report_inputs/agg_index_los.csv  (group 9100301 = all LER; 9100302-9100305 = index types)
# =============================================================================

#' @param indexIds 9100301 (all) first, then the four type cohorts.   @param excludedIds their excluded counterparts (id + 60).
extract_index_los <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable,
                              indexIds = 9100301:9100305, excludedIds = 9100361:9100365, inpatientConceptId = 9201L,
                              output_dir = "output", minCellCount = 5L) {
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)
  q <- function(sql, ...) {
    r <- DatabaseConnector::querySql(conn, SqlRender::translate(SqlRender::render(sql, cdm = cdmDatabaseSchema, work = workDatabaseSchema,
           cohort = cohortTable, ...), targetDialect = "sql server"))
    names(r) <- tolower(names(r)); r
  }
  type_ids <- indexIds[-1]; ex_types <- excludedIds[-1]; all_id <- indexIds[1]
  tid <- paste(type_ids, collapse = ","); eid <- paste(ex_types, collapse = ",")
  # one row per patient with a stay (merged), then grouped: group 0 = all, otherwise the index type
  res <- q("
WITH pop AS (
  SELECT c.subject_id AS person_id, MIN(c.cohort_start_date) AS idx,
         MAX(CASE WHEN c.cohort_definition_id IN (@eid) THEN c.cohort_definition_id - 60 ELSE c.cohort_definition_id END) AS type_id
    FROM @work.@cohort c WHERE c.cohort_definition_id IN (@tid) OR c.cohort_definition_id IN (@eid) GROUP BY c.subject_id),
stay AS (
  SELECT p.person_id, p.type_id, p.idx,
         DATEDIFF(day, MIN(v.visit_start_date), MAX(COALESCE(v.visit_end_date, v.visit_start_date))) AS los,
         DATEDIFF(day, p.idx, MAX(COALESCE(v.visit_end_date, v.visit_start_date))) AS post
    FROM pop p
    JOIN @cdm.visit_occurrence v ON v.person_id = p.person_id AND v.visit_concept_id = @ip
         AND v.visit_start_date <= p.idx AND COALESCE(v.visit_end_date, v.visit_start_date) >= p.idx
   GROUP BY p.person_id, p.type_id, p.idx),
g AS (SELECT type_id AS grp, los, post FROM stay UNION ALL SELECT 0 AS grp, los, post FROM stay),
pc AS (
  SELECT grp, los, post,
         PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY los)  OVER (PARTITION BY grp) AS los_p25,
         PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY los)  OVER (PARTITION BY grp) AS los_p50,
         PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY los)  OVER (PARTITION BY grp) AS los_p75,
         PERCENTILE_CONT(0.90) WITHIN GROUP (ORDER BY los)  OVER (PARTITION BY grp) AS los_p90,
         PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY post) OVER (PARTITION BY grp) AS post_p25,
         PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY post) OVER (PARTITION BY grp) AS post_p50,
         PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY post) OVER (PARTITION BY grp) AS post_p75
    FROM g)
SELECT grp, COUNT(*) AS n_stay, AVG(CAST(los AS FLOAT)) AS mean_los,
       MAX(los_p25) AS los_p25, MAX(los_p50) AS los_p50, MAX(los_p75) AS los_p75, MAX(los_p90) AS los_p90,
       MAX(post_p25) AS post_p25, MAX(post_p50) AS post_p50, MAX(post_p75) AS post_p75,
       SUM(CASE WHEN los = 0 THEN 1 ELSE 0 END) AS n_los_0,
       SUM(CASE WHEN los >= 7 THEN 1 ELSE 0 END) AS n_los_ge7,
       SUM(CASE WHEN los >= 14 THEN 1 ELSE 0 END) AS n_los_ge14
  FROM pc GROUP BY grp ORDER BY grp;", tid = tid, eid = eid, ip = as.integer(inpatientConceptId))
  # ---- discharge disposition of the index hospitalization (non-home discharge) ----------------------------------------------------------
  # Materialise the home / expired concept sets ONCE (as temp tables on this connection): referenced as CTEs they are re-evaluated per row, which made the
  # query far too slow against a full vocabulary.
  DatabaseConnector::executeSql(conn, SqlRender::translate(SqlRender::render("
IF OBJECT_ID('tempdb..#nhd_home') IS NOT NULL DROP TABLE #nhd_home;
SELECT DISTINCT cid INTO #nhd_home FROM (
  SELECT concept_id AS cid FROM @cdm.concept WHERE vocabulary_id = 'UB04 Pt dis status' AND concept_code IN ('01', '06') AND invalid_reason IS NULL
  UNION SELECT 8536 AS cid
  UNION SELECT cr.concept_id_2 AS cid FROM @cdm.concept_relationship cr
          JOIN @cdm.concept a ON a.concept_id = cr.concept_id_1 AND a.vocabulary_id = 'UB04 Pt dis status' AND a.concept_code IN ('01', '06') AND a.invalid_reason IS NULL
         WHERE cr.relationship_id = 'Maps to' AND cr.invalid_reason IS NULL) h;
IF OBJECT_ID('tempdb..#nhd_exp') IS NOT NULL DROP TABLE #nhd_exp;
SELECT DISTINCT cid INTO #nhd_exp FROM (
  SELECT concept_id AS cid FROM @cdm.concept WHERE vocabulary_id = 'UB04 Pt dis status' AND concept_code IN ('20', '40', '41', '42') AND invalid_reason IS NULL
  UNION SELECT cr.concept_id_2 AS cid FROM @cdm.concept_relationship cr
          JOIN @cdm.concept a ON a.concept_id = cr.concept_id_1 AND a.vocabulary_id = 'UB04 Pt dis status' AND a.concept_code IN ('20', '40', '41', '42') AND a.invalid_reason IS NULL
         WHERE cr.relationship_id = 'Maps to' AND cr.invalid_reason IS NULL) e;", cdm = cdmDatabaseSchema), targetDialect = "sql server"), progressBar = FALSE, reportOverallTime = FALSE)
  disp <- q("
WITH pop AS (
  SELECT c.subject_id AS person_id, MIN(c.cohort_start_date) AS idx,
         MAX(CASE WHEN c.cohort_definition_id IN (@eid) THEN c.cohort_definition_id - 60 ELSE c.cohort_definition_id END) AS type_id
    FROM @work.@cohort c WHERE c.cohort_definition_id IN (@tid) OR c.cohort_definition_id IN (@eid) GROUP BY c.subject_id),
dv AS (
  SELECT p.person_id, p.type_id, v.discharged_to_concept_id AS dc,
         UPPER(REPLACE(REPLACE(REPLACE(LTRIM(RTRIM(v.discharged_to_source_value)), CHAR(9), ''), CHAR(10), ''), CHAR(13), '')) AS dsv,
         ROW_NUMBER() OVER (PARTITION BY p.person_id ORDER BY COALESCE(v.visit_end_date, v.visit_start_date) DESC, v.visit_occurrence_id DESC) AS rn
    FROM pop p
    JOIN @cdm.visit_occurrence v ON v.person_id = p.person_id AND v.visit_concept_id = @ip
         AND v.visit_start_date <= p.idx AND COALESCE(v.visit_end_date, v.visit_start_date) >= p.idx),
cls AS (
  SELECT dv.person_id, dv.type_id,
         CASE WHEN dv.dc IS NOT NULL AND dv.dc <> 0 AND vc.concept_id IS NOT NULL THEN 1 ELSE 0 END AS known,
         CASE WHEN dv.dc IN (SELECT cid FROM #nhd_home) OR dv.dsv IN ('01', '06', 'HO', 'HH', 'HM', 'AM', 'HOME') THEN 1 ELSE 0 END AS home_flag,
         CASE WHEN dv.dc IN (SELECT cid FROM #nhd_exp) OR dv.dsv IN ('20', '40', '41', '42') THEN 1 ELSE 0 END AS exp_flag
    FROM dv
    LEFT JOIN @cdm.concept vc ON vc.concept_id = dv.dc AND vc.invalid_reason IS NULL AND vc.concept_name NOT IN ('No matching concept', 'Unknown concept')
   WHERE dv.rn = 1),
g AS (SELECT type_id AS grp, known, home_flag, exp_flag FROM cls UNION ALL SELECT 0 AS grp, known, home_flag, exp_flag FROM cls)
SELECT grp, COUNT(*) AS n_stay2,
       SUM(known) AS n_known,
       SUM(CASE WHEN known = 1 AND home_flag = 1 THEN 1 ELSE 0 END) AS n_home,
       SUM(CASE WHEN known = 1 AND home_flag = 0 THEN 1 ELSE 0 END) AS n_nonhome,
       SUM(CASE WHEN known = 1 AND exp_flag = 1 THEN 1 ELSE 0 END) AS n_expired,
       SUM(CASE WHEN known = 1 AND home_flag = 0 AND exp_flag = 0 THEN 1 ELSE 0 END) AS n_nonhome_alive
  FROM g GROUP BY grp ORDER BY grp;", tid = tid, eid = eid, ip = as.integer(inpatientConceptId))

  npop <- q("SELECT CASE WHEN c.cohort_definition_id IN (@eid) THEN c.cohort_definition_id - 60 ELSE c.cohort_definition_id END AS grp, COUNT(DISTINCT c.subject_id) AS n_pop
             FROM @work.@cohort c WHERE c.cohort_definition_id IN (@tid) OR c.cohort_definition_id IN (@eid)
             GROUP BY CASE WHEN c.cohort_definition_id IN (@eid) THEN c.cohort_definition_id - 60 ELSE c.cohort_definition_id END;", tid = tid, eid = eid)
  npop <- rbind(npop, data.frame(grp = 0L, n_pop = sum(npop$n_pop)))
  out <- merge(data.frame(grp = c(0L, type_ids)), merge(npop, res, by = "grp", all.x = TRUE), by = "grp", all.x = TRUE)
  num <- c("n_stay", "n_los_0", "n_los_ge7", "n_los_ge14"); for (v in num) out[[v]][is.na(out[[v]])] <- 0L
  small <- function(x) x > 0 & x < minCellCount
  # complementary suppression: a count is suppressed if it is 1-4, or if its complement within the group is 1-4
  n_no_stay <- out$n_pop - out$n_stay
  sup_stay <- small(out$n_stay) | small(n_no_stay)
  sup_c <- function(v) small(out[[v]]) | small(out$n_stay - out[[v]])
  show_pct <- out$n_stay >= minCellCount & !sup_stay        # percentiles/mean only when enough patients have a stay
  res2 <- data.frame(group = ifelse(out$grp == 0L, all_id, out$grp), n_patients = out$n_pop,
                     n_inpatient_stay = ifelse(sup_stay, -minCellCount, out$n_stay),
                     mean_los_days = ifelse(show_pct, out$mean_los, NA), los_p25_days = ifelse(show_pct, out$los_p25, NA),
                     los_median_days = ifelse(show_pct, out$los_p50, NA), los_p75_days = ifelse(show_pct, out$los_p75, NA),
                     los_p90_days = ifelse(show_pct, out$los_p90, NA),
                     post_p25_days = ifelse(show_pct, out$post_p25, NA), post_median_days = ifelse(show_pct, out$post_p50, NA),
                     post_p75_days = ifelse(show_pct, out$post_p75, NA),
                     n_los_0_days = ifelse(sup_c("n_los_0"), -minCellCount, out$n_los_0),
                     n_los_7_or_more_days = ifelse(sup_c("n_los_ge7"), -minCellCount, out$n_los_ge7),
                     n_los_14_or_more_days = ifelse(sup_c("n_los_ge14"), -minCellCount, out$n_los_ge14), stringsAsFactors = FALSE)
  res2$n_patients <- ifelse(res2$n_patients > 0 & res2$n_patients < minCellCount, -minCellCount, res2$n_patients)
  dir.create(file.path(output_dir, "report_inputs"), recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(res2, file.path(output_dir, "report_inputs", "agg_index_los.csv"), row.names = FALSE, na = "")
  message("[index LOS] Wrote ", file.path(output_dir, "report_inputs", "agg_index_los.csv"))

  # ---- disposition output: complementary suppression inside each partition -----------------------------------------------------------
  d2 <- merge(data.frame(grp = c(0L, type_ids)), disp, by = "grp", all.x = TRUE)
  for (v in c("n_stay2", "n_known", "n_home", "n_nonhome", "n_expired", "n_nonhome_alive")) d2[[v]][is.na(d2[[v]])] <- 0L
  d2 <- merge(d2, npop, by = "grp", all.x = TRUE)
  sm <- function(x) x > 0 & x < minCellCount
  supp <- function(...) { cols <- list(...); n <- length(cols[[1]]); out <- lapply(cols, function(x) sm(x))
    for (i in seq_len(n)) { k <- sapply(cols, function(x) x[i]); sp <- sapply(out, function(o) o[i])
      if (sum(sp) == 1L && any(!sp & k >= 0)) { cand <- which(!sp); j <- cand[which.min(k[cand])]; out[[j]][i] <- TRUE } }
    out }
  # partitions: stay = known + unknown ; known = home + nonhome ; nonhome = expired + nonhome_alive
  unk <- d2$n_stay2 - d2$n_known
  s1 <- supp(d2$n_known, unk); s2 <- supp(d2$n_home, d2$n_nonhome); s3 <- supp(d2$n_expired, d2$n_nonhome_alive)
  mk <- function(x, sp) ifelse(sp, -minCellCount, x)
  disp_out <- data.frame(group = ifelse(d2$grp == 0L, all_id, d2$grp), n_patients = ifelse(sm(d2$n_pop), -minCellCount, d2$n_pop),
                         n_inpatient_stay = mk(d2$n_stay2, sm(d2$n_stay2)), n_known_disposition = mk(d2$n_known, s1[[1]]),
                         n_home = mk(d2$n_home, s2[[1]]), n_nonhome = mk(d2$n_nonhome, s2[[2]]),
                         n_expired = mk(d2$n_expired, s3[[1]]), n_nonhome_alive = mk(d2$n_nonhome_alive, s3[[2]]), stringsAsFactors = FALSE)
  utils::write.csv(disp_out, file.path(output_dir, "report_inputs", "agg_index_disposition.csv"), row.names = FALSE)
  message("[index disposition] Wrote ", file.path(output_dir, "report_inputs", "agg_index_disposition.csv"))
  invisible(res2)
}
