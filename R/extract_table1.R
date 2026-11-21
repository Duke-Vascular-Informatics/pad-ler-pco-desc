# =============================================================================
# R/extract_table1.R — Table 1 patient characteristics (demographics + selected comorbidities), by index procedure type
#
# PURPOSE
#   A curated Table 1 in the style of pad-amp-nhd-val (age median/IQR, sex, race, ethnicity) plus the comorbidities the study team asked for (diabetes,
#   end-stage renal disease, coronary artery disease) and the CLTI presentation (tissue loss, rest pain). Aggregated INSIDE SQL Server; no person-level
#   rows reach R. IRB scope (Pro00119168): only study patients (eligible CLTI first-LER: cohorts 9100302-5 plus excluded 9100362-5) are read.
#
# DEFINITIONS (all concept ids verified [vocab query 2026-11-21] against omop_vocab; descendants via concept_ancestor, standard + valid only)
#   age               floor(days from birth to the index date / 365.25), as in pad-amp-nhd-val (birth_datetime, else a date built from year/month/day of birth)
#   sex               gender_concept_id: 8507 MALE, 8532 FEMALE
#   race              race_concept_id: 8527 White, 8516 Black or African American, 0 not recorded; everything else (incl. 8515 Asian) = "Asian, American Indian
#                     or Alaska Native, or other" (the remainder, as in pad-amp-nhd-val)
#   ethnicity         ethnicity_concept_id: 38003563 Hispanic or Latino, 38003564 Not Hispanic or Latino; otherwise not recorded
#   diabetes          [DVI] Diabetes Mellitus (ATLAS 1890854; catalog diabetes_mellitus, aligned): 201820 Diabetes mellitus + 442793 Complication due to diabetes
#                     mellitus, with descendants
#   ESRD              [DVI] Dialysis-dependent ESRD (ATLAS 1889936): 193782 End-stage renal disease (Condition, with descendants) OR 4179226 Dependence on dialysis
#                     due to end stage renal disease (Observation domain, with descendants). The set's "include mapped" flag is not applied (conditions
#                     are already stored as standard concepts). NOTE: the local catalog entry end_stage_renal_disease (193782 + 443611 CKD stage 5) differs;
#                     the authoritative [DVI] definition is used here.
#   CAD               [DVI] Coronary Artery Disease (ATLAS 1889889): 317576 Coronary arteriosclerosis, with descendants
#   comorbidity window   recorded ON OR BEFORE the index date, anywhere in the patient's available history (patients with little prior observation have little
#                     recorded history, so these are minimum prevalences)
#   CLTI presentation the study's own CLTI rule, split: tissue loss = ischemic ulcer 4029926, ischemic gangrene 4291464, gangrenous disorder 439928 (with
#                     descendants) or 35615028 (exact); rest pain = 4325344 (with descendants); recorded from 365 days before through the index date; not
#                     mutually exclusive (catalog pad_indication_tissue_loss / pad_indication_rest_pain)
#
# PRIVACY: counts below minCellCount use the -minCellCount sentinel with complementary suppression inside each partition (sex, race, ethnicity) and for
#   each yes/no count against its complement; age percentiles only when at least minCellCount patients. Minimum and maximum age are never reported.
#
# OUTPUT  <output_dir>/report_inputs/agg_table1.csv  (group 9100301 = all LER; 9100302-9100305 = index types)
# =============================================================================

extract_table1 <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable,
                           indexIds = 9100301:9100305, excludedIds = 9100361:9100365, output_dir = "output", minCellCount = 5L) {
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)
  rd <- function(sql, ...) SqlRender::translate(SqlRender::render(sql, cdm = cdmDatabaseSchema, work = workDatabaseSchema, cohort = cohortTable, ...), targetDialect = "sql server")
  type_ids <- indexIds[-1]; ex_types <- excludedIds[-1]; all_id <- indexIds[1]
  tid <- paste(type_ids, collapse = ","); eid <- paste(ex_types, collapse = ",")
  # descendant concept-id sets, materialised once as temp tables (re-evaluating concept_ancestor per patient is far too slow)
  desc_tbl <- function(name, ancestors, extra_exact = NULL) {
    DatabaseConnector::executeSql(conn, rd(sprintf("
IF OBJECT_ID('tempdb..#%s') IS NOT NULL DROP TABLE #%s;
SELECT DISTINCT d.concept_id AS cid INTO #%s
  FROM @cdm.concept_ancestor ca JOIN @cdm.concept d ON d.concept_id = ca.descendant_concept_id AND d.standard_concept = 'S' AND d.invalid_reason IS NULL
 WHERE ca.ancestor_concept_id IN (%s)%s;", name, name, name, paste(ancestors, collapse = ","),
      if (length(extra_exact)) sprintf(" UNION SELECT %s", paste(extra_exact, collapse = " UNION SELECT ")) else "")), progressBar = FALSE, reportOverallTime = FALSE)
  }
  desc_tbl("t1_dm",     c(201820, 442793))                    # [DVI] Diabetes Mellitus 1890854
  desc_tbl("t1_esrd_c", 193782)                               # [DVI] Dialysis-dependent ESRD 1889936, condition part
  desc_tbl("t1_esrd_o", 4179226)                              # [DVI] Dialysis-dependent ESRD 1889936, observation part (domain Observation)
  desc_tbl("t1_cad",    317576)                               # [DVI] Coronary Artery Disease 1889889
  desc_tbl("t1_rest",   4325344)                              # catalog pad_indication_rest_pain
  desc_tbl("t1_tissue", c(4029926, 4291464, 439928), 35615028)  # catalog pad_indication_tissue_loss (35615028 exact, no descendants)
  on.exit(try(DatabaseConnector::executeSql(conn, "DROP TABLE #t1_dm; DROP TABLE #t1_esrd_c; DROP TABLE #t1_esrd_o; DROP TABLE #t1_cad; DROP TABLE #t1_rest; DROP TABLE #t1_tissue;",
                                            progressBar = FALSE, reportOverallTime = FALSE), silent = TRUE), add = TRUE, after = FALSE)

  # Study patients, and ONLY their relevant condition / observation rows, are pulled into small temp tables ONCE (a per-patient EXISTS against the full
  # clinical tables is far too slow on a real CDM).
  DatabaseConnector::executeSql(conn, rd("
IF OBJECT_ID('tempdb..#t1_pop') IS NOT NULL DROP TABLE #t1_pop;
SELECT c.subject_id AS person_id, MIN(c.cohort_start_date) AS idx,
       MAX(CASE WHEN c.cohort_definition_id IN (@eid) THEN c.cohort_definition_id - 60 ELSE c.cohort_definition_id END) AS type_id
  INTO #t1_pop FROM @work.@cohort c WHERE c.cohort_definition_id IN (@tid) OR c.cohort_definition_id IN (@eid) GROUP BY c.subject_id;
IF OBJECT_ID('tempdb..#t1_cond') IS NOT NULL DROP TABLE #t1_cond;
SELECT co.person_id, co.condition_start_date AS d, co.condition_concept_id AS cid
  INTO #t1_cond FROM @cdm.condition_occurrence co JOIN #t1_pop p ON p.person_id = co.person_id AND co.condition_start_date <= p.idx
 WHERE co.condition_concept_id IN (SELECT cid FROM #t1_dm UNION SELECT cid FROM #t1_esrd_c UNION SELECT cid FROM #t1_cad UNION SELECT cid FROM #t1_rest UNION SELECT cid FROM #t1_tissue);
IF OBJECT_ID('tempdb..#t1_obs') IS NOT NULL DROP TABLE #t1_obs;
SELECT ob.person_id, ob.observation_date AS d, ob.observation_concept_id AS cid
  INTO #t1_obs FROM @cdm.observation ob JOIN #t1_pop p ON p.person_id = ob.person_id AND ob.observation_date <= p.idx
 WHERE ob.observation_concept_id IN (SELECT cid FROM #t1_esrd_o);", tid = tid, eid = eid), progressBar = FALSE, reportOverallTime = FALSE)
  on.exit(try(DatabaseConnector::executeSql(conn, "DROP TABLE #t1_pop; DROP TABLE #t1_cond; DROP TABLE #t1_obs;", progressBar = FALSE, reportOverallTime = FALSE), silent = TRUE), add = TRUE, after = FALSE)

  res <- DatabaseConnector::querySql(conn, rd("
WITH f AS (
  SELECT p.person_id, p.type_id,
         FLOOR(DATEDIFF(day, COALESCE(pe.birth_datetime, DATEFROMPARTS(pe.year_of_birth, COALESCE(pe.month_of_birth, 7), COALESCE(pe.day_of_birth, 1))), p.idx) / 365.25) AS age,
         pe.gender_concept_id AS sex, pe.race_concept_id AS race, pe.ethnicity_concept_id AS eth,
         CASE WHEN EXISTS (SELECT 1 FROM #t1_cond x WHERE x.person_id = p.person_id AND x.cid IN (SELECT cid FROM #t1_dm)) THEN 1 ELSE 0 END AS dm,
         CASE WHEN EXISTS (SELECT 1 FROM #t1_cond x WHERE x.person_id = p.person_id AND x.cid IN (SELECT cid FROM #t1_esrd_c))
                OR EXISTS (SELECT 1 FROM #t1_obs o WHERE o.person_id = p.person_id) THEN 1 ELSE 0 END AS esrd,
         CASE WHEN EXISTS (SELECT 1 FROM #t1_cond x WHERE x.person_id = p.person_id AND x.cid IN (SELECT cid FROM #t1_cad)) THEN 1 ELSE 0 END AS cad,
         CASE WHEN EXISTS (SELECT 1 FROM #t1_cond x WHERE x.person_id = p.person_id AND x.d >= DATEADD(day, -365, p.idx) AND x.cid IN (SELECT cid FROM #t1_tissue)) THEN 1 ELSE 0 END AS tissue,
         CASE WHEN EXISTS (SELECT 1 FROM #t1_cond x WHERE x.person_id = p.person_id AND x.d >= DATEADD(day, -365, p.idx) AND x.cid IN (SELECT cid FROM #t1_rest)) THEN 1 ELSE 0 END AS rest
    FROM #t1_pop p JOIN @cdm.person pe ON pe.person_id = p.person_id),
g AS (SELECT type_id AS grp, age, sex, race, eth, dm, esrd, cad, tissue, rest FROM f UNION ALL SELECT 0 AS grp, age, sex, race, eth, dm, esrd, cad, tissue, rest FROM f),
pc AS (SELECT grp, age, sex, race, eth, dm, esrd, cad, tissue, rest,
         PERCENTILE_CONT(0.25) WITHIN GROUP (ORDER BY age) OVER (PARTITION BY grp) AS a25,
         PERCENTILE_CONT(0.50) WITHIN GROUP (ORDER BY age) OVER (PARTITION BY grp) AS a50,
         PERCENTILE_CONT(0.75) WITHIN GROUP (ORDER BY age) OVER (PARTITION BY grp) AS a75 FROM g)
SELECT grp, COUNT(*) AS n_patients, MAX(a25) AS age_p25, MAX(a50) AS age_median, MAX(a75) AS age_p75,
       SUM(CASE WHEN sex = 8507 THEN 1 ELSE 0 END) AS n_male, SUM(CASE WHEN sex = 8532 THEN 1 ELSE 0 END) AS n_female,
       SUM(CASE WHEN race = 8527 THEN 1 ELSE 0 END) AS n_race_white, SUM(CASE WHEN race = 8516 THEN 1 ELSE 0 END) AS n_race_black,
       SUM(CASE WHEN race = 0 OR race IS NULL THEN 1 ELSE 0 END) AS n_race_unrecorded,
       SUM(CASE WHEN eth = 38003563 THEN 1 ELSE 0 END) AS n_eth_hispanic, SUM(CASE WHEN eth = 38003564 THEN 1 ELSE 0 END) AS n_eth_not_hispanic,
       SUM(dm) AS n_diabetes, SUM(esrd) AS n_esrd, SUM(cad) AS n_cad, SUM(tissue) AS n_tissue_loss, SUM(rest) AS n_rest_pain
  FROM pc GROUP BY grp ORDER BY grp;", tid = tid, eid = eid))
  names(res) <- tolower(names(res))
  o <- merge(data.frame(grp = c(0L, type_ids)), res, by = "grp", all.x = TRUE)
  for (v in setdiff(names(o), c("grp", "age_p25", "age_median", "age_p75"))) o[[v]][is.na(o[[v]])] <- 0L
  n <- o$n_patients
  o$n_sex_other     <- n - o$n_male - o$n_female
  o$n_race_other    <- n - o$n_race_white - o$n_race_black - o$n_race_unrecorded      # Asian, AI/AN, other (incl. 8515 Asian)
  o$n_eth_unrecorded <- n - o$n_eth_hispanic - o$n_eth_not_hispanic
  sm <- function(x) x > 0 & x < minCellCount
  # suppression: a cell is suppressed if 1-4; inside a partition, if exactly one cell is suppressed the smallest published one is too
  part <- function(cols) {
    sp <- lapply(cols, function(v) sm(o[[v]]))
    for (i in seq_len(nrow(o))) { s <- sapply(sp, function(x) x[i]); if (sum(s) == 1L) {
      vals <- sapply(cols, function(v) o[[v]][i]); cand <- which(!s); sp[[cand[which.min(vals[cand])]]][i] <- TRUE } }
    stats::setNames(sp, cols) }
  sup <- c(part(c("n_male", "n_female", "n_sex_other")), part(c("n_race_white", "n_race_black", "n_race_other", "n_race_unrecorded")),
           part(c("n_eth_hispanic", "n_eth_not_hispanic", "n_eth_unrecorded")))
  for (v in c("n_diabetes", "n_esrd", "n_cad", "n_tissue_loss", "n_rest_pain")) sup[[v]] <- sm(o[[v]]) | sm(n - o[[v]])   # also against the complement
  out <- o[, c("grp", "n_patients")]
  names(out)[1] <- "group"; out$group <- ifelse(o$grp == 0L, all_id, o$grp)
  out$n_patients <- ifelse(sm(n), -minCellCount, n)
  show_age <- n >= minCellCount
  out$age_median <- ifelse(show_age, o$age_median, NA); out$age_p25 <- ifelse(show_age, o$age_p25, NA); out$age_p75 <- ifelse(show_age, o$age_p75, NA)
  for (v in names(sup)) out[[v]] <- ifelse(sup[[v]], -minCellCount, o[[v]])
  dir.create(file.path(output_dir, "report_inputs"), recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(out, file.path(output_dir, "report_inputs", "agg_table1.csv"), row.names = FALSE, na = "")
  message("[table 1] Wrote ", file.path(output_dir, "report_inputs", "agg_table1.csv"))
  invisible(out)
}
