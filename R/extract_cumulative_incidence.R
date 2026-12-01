# =============================================================================
# R/extract_cumulative_incidence.R — PRIMARY outcome analysis: competing-risk cumulative incidence with
#                                    inverse-probability-of-censoring weights (IPCW)
#
# PURPOSE
#   The cohort-based CohortIncidence tables (Strategus) are a complete-case analysis: for a 3- or 5-year horizon they
#   keep only patients observed that long (or who died), so patients lost to follow-up are silently dropped and long-horizon
#   rates are biased if loss relates to the outcome. This step is the PRIMARY analysis instead (study team, 2026-11-19):
#     * ONE population per horizon (all CLTI first-LER patients who COULD have been observed to the horizon), no
#       follow-up eligibility rule;
#     * loss to follow-up (observation ends before the horizon, patient alive) handled by IPCW: a Cox model of the
#       censoring hazard on baseline covariates gives each patient with a fully observed status the weight
#       1 / P(still observed at their event/horizon time | covariates);
#     * DEATH is a COMPETING EVENT, never weighted away: for each outcome we estimate three mutually exclusive
#       cumulative proportions at the horizon: outcome (first event), died WITHOUT the outcome, and neither
#       (alive and outcome-free). They add to 1. For all-cause mortality itself the outcome is death.
#   A third, COHORT-BASED complete-case estimator (estimator "cohort"; patients with >= h days of observation or death within h, all deaths from
#   the death table) is the comparison the study team asked for; it is computed here because CohortIncidence cannot count deaths recorded after
#   observation ends (its SQL clips time at risk to the observation period).
#   A covariate-free version (censoring modeled by Kaplan-Meier, i.e. the Aalen-Johansen estimator) is reported beside it
#   so the effect of the covariate weights is visible. The cohort-based tables remain in the report as a comparison.
#
# ESTIMATOR (per type x outcome x horizon h; "pop" = persons indexed >= h days before the CDM's last observation end)
#   T = min(outcome time, death time, h).  delta = 1 outcome | 2 death without outcome | 0 alive and outcome-free to h.
#   A patient's status is KNOWN if an event occurs while observed, or observation lasts to h; otherwise (observation ended
#   earlier, no event) the patient is censored (loss). Known patients get W = 1/G(T | x), G = censoring survival from the
#   Cox model (truncated at the 99th percentile of W). Estimates: F1 = sum(W*[delta=1]) / sum(W) over known patients, F2
#   likewise for delta = 2, F0 for delta = 0 (Hajek-normalised IPCW; F1 + F2 + F0 = 1).
#   Censoring time C = end of the observation period containing the index date. Deaths are taken from the death table;
#   for non-death outcomes a death recorded after C is usable only if it falls within death_grace_days (default 182 = 6 months)
#   of C (see DEATH GRACE WINDOW below; later deaths leave the patient censored at C), for the mortality
#   outcome a recorded death after C IS observed (the death table is not limited to the observation period).
#
# NEW-ONSET / AT-RISK: identical to CohortIncidence (cleanWindow per outcome from output/report_inputs/agg_outcome_def.csv):
#   a patient with an earlier outcome episode whose end + cleanWindow reaches day 1 is not at risk for that outcome.
#
# DEATH GRACE WINDOW (study-team decision, 2026-12-01; death_grace_days, default 182): for non-death outcomes a patient's status is
#   normally known only while observed, so a patient followed consistently who then dies at home or outside Duke was treated as lost
#   to follow-up at their last visit, and IPCW handed their weight to survivors, undercounting competing deaths. A death recorded within
#   death_grace_days after observation ends is now an observed competing death ("died without the outcome"), ASSUMING no unrecorded
#   outcome in that gap. Deaths later than that, or after the horizon, still censor at observation end. 0 = the earlier behaviour.
#
# MORTALITY (study-team decision, 2026-11-20): the death table is not limited to observation periods (about half of first-year deaths fall
#   after the last observation period ends), and the death-capture diagnostic found death counts steady per quarter up to the latest
#   death date. We therefore ASSUME COMPLETE DEATH CAPTURE up to `death_coverage_date` (data-driven: the latest death recorded among study
#   patients) and follow every patient for death to that date: for the mortality outcome there is no loss to follow-up and no weighting.
#   This is an assumption, not a verified fact: a death of a patient who left the system that was never recorded counts as survival.
#   It is stated as a limitation in the report. Set mortality_follow_up = "observation_end" to revert.
#
# CIs: percentile bootstrap over patients (B resamples, censoring models refitted every time).
#
# PRIVACY: person-level times and covariates are read INTO R MEMORY on the secure host only; nothing person-level is written.
#   Output is aggregate: counts and proportions per type x outcome x horizon. Observed-event counts below minCellCount use the
#   -minCellCount sentinel and every proportion that would reveal a suppressed count is blanked (an outcome proportion with < 5
#   observed events, a death proportion with < 5 observed deaths, and the 'neither' proportion if either is suppressed).
#
# LIMITS: IPCW assumes censoring is independent of the outcome given the covariates; covariates are demographics plus recent
#   utilisation (visits, distinct conditions in the year before the index date) and prior observation, so patients with no
#   history have little to condition on. Observation-period end is only a proxy for loss to follow-up.
#
# SUBGROUPS (added 2026-11-22, for the interactive dashboard; subgroups = TRUE):
#   The same estimates are also computed inside four baseline subgroups, each crossed with the index types: age >= 65 at the index date,
#   female, diabetes, dialysis-dependent ESRD. Definitions are IDENTICAL to Table 1 (R/extract_table1.R; concept ids verified
#   [vocab query 2026-11-21]): age = floor(days from birth to the index date / 365.25); female = gender_concept_id 8532 FEMALE;
#   diabetes = [DVI] Diabetes Mellitus (ATLAS 1890854): 201820 + 442793 with descendants; ESRD = [DVI] Dialysis-dependent ESRD
#   (ATLAS 1889936): 193782 (Condition) or 4179226 (Observation), with descendants; comorbidities recorded on or before the index date.
#   The censoring model is fitted ONCE on the whole horizon population (as for the index types); subgroups only restrict the rows
#   averaged, so subgroup and overall estimates use the same weights. Since 2026-11-30 each subgroup's COMPLEMENT is exported too (under 65,
#   male, no diabetes, no ESRD) for the dashboard's side-by-side view. COMPLEMENTARY suppression against the all-patient row is symmetric:
#   a cell is blanked when the rest of the all-patient row (all minus this group, i.e. its partner) has 1-4 persons, outcome events or
#   deaths, so a small partner cannot be recovered by subtraction; a cell that is itself small is blanked as usual.
#   Subgroup rows go to a SEPARATE file (agg_cif_subgroups.csv) so agg_cif.csv and the report repo are unchanged.
#
# OUTPUT  <output_dir>/report_inputs/agg_cif.csv, agg_cif_subgroups.csv (if subgroups = TRUE), agg_cif_diagnostics.csv, agg_cif_settings.csv
# =============================================================================

#' @param indexIds Index cohort ids: 9100301 (all) first, then the four type cohorts (a partition of "all").
#' @param excludedIds Their excluded counterparts (id + 60); with the index cohorts they give the full eligible population.
#' @param mortalityId The all-cause mortality outcome cohort id (outcome = death; no competing event).
#' @param horizons Horizons in days after the index date.
#' @param shortHorizons Horizons (subset of `horizons`) estimated ONLY for `shortOutcomeIds` (the perioperative complications and inpatient readmission; added
#'   2026-11-30 for the dashboard's 7/14/30/60/90-day view). Mortality and the long-term outcomes are not estimated at these horizons, which
#'   keeps the run time and agg_cif.csv small and leaves the report (windows 30/90/365/1095/1825) unchanged.
#' @param B Bootstrap resamples (200 for PRCC; ~30 for a quick synthetic check).
#' @param mortality_follow_up How all-cause MORTALITY is followed. "coverage_date" (default): ASSUMES death capture is complete up to
#'   `death_coverage_date`, so every patient is followed for death to that date (no censoring at observation end, no weights);
#'   "observation_end": patients are censored at the end of their observation period (the earlier behaviour). Other outcomes are always
#'   censored at observation end (their events are only recorded during observation).
#' @param death_coverage_date Date through which death capture is assumed complete. NULL = DATA-DRIVEN: the latest death date recorded
#'   among the study patients (the quarterly death counts in the death-capture diagnostic showed no fall-off up to it).
#' @param subgroups If TRUE (default), also estimate within the baseline subgroups (age >= 65, female, diabetes, ESRD) and write
#'   agg_cif_subgroups.csv. Set FALSE to reproduce the earlier output exactly.
#' @param death_grace_days Non-death outcomes only: a death recorded within this many days after the end of the patient's observation
#'   period counts as an observed competing death (died without the outcome) instead of loss to follow-up, assuming no unrecorded
#'   outcome in between (study-team decision 2026-12-01; default 182 days = 6 months). 0 reproduces the earlier output exactly.
#' @param ampId,ampCompeteIds MAJOR AMPUTATION AS A SECOND COMPETING EVENT (study-team decision 2026-12-01): for the outcomes in `ampCompeteIds`
#'   (default repeat LER, 9100319) a recorded major amputation (`ampId`, 9100317) before the outcome removes the patient from risk of the
#'   outcome (the limb is gone), so it is reported as its own competing event, "amputation without the outcome", next to death. First event wins;
#'   ties resolve outcome, then amputation, then death. Only recorded (in-observation) amputations count. Set ampCompeteIds = integer(0) to switch off.
#' @param .mod_ppl TEST ONLY: function applied to the person table after follow-up times are derived (to simulate loss).
#' @param keep_ids TEST ONLY: restrict to these person ids (used to compare with CohortIncidence's cohort population).
#' @return Invisibly, list(cif, diagnostics).
extract_cumulative_incidence <- function(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTable,
                                         indexIds = 9100301:9100305, excludedIds = 9100361:9100365,
                                         mortalityId = 9100310L, horizons = c(7L, 14L, 30L, 60L, 90L, 365L, 1095L, 1825L),
                                         output_dir = "output", minCellCount = 5L, B = 200L, seed = 20261119L,
                                         trunc_pct = 0.99, keep_ids = NULL, .mod_ppl = NULL,
                                         mortality_follow_up = c("coverage_date", "observation_end"), death_coverage_date = NULL,
                                         subgroups = TRUE, death_grace_days = 182L, ampId = 9100317L, ampCompeteIds = 9100319L, shortHorizons = c(7L, 14L, 60L), shortOutcomeIds = c(9100311:9100316, 9100320L)) {
  stopifnot(requireNamespace("survival", quietly = TRUE))   # recommended package shipped with R
  rin <- file.path(output_dir, "report_inputs")
  od <- utils::read.csv(file.path(rin, "agg_outcome_def.csv"), stringsAsFactors = FALSE)
  od <- od[od$outcome_cohort_definition_id < 9100340 & !duplicated(od$outcome_cohort_definition_id), ]   # base outcomes only
  out_ids <- od$outcome_cohort_definition_id
  clean <- as.integer(od$clean_window)
  type_ids <- indexIds[-1]; ex_types <- excludedIds[-1]; all_id <- indexIds[1]

  # ---- 1. person-level read (memory only) -------------------------------------------------------------
  conn <- DatabaseConnector::connect(connectionDetails)
  on.exit(DatabaseConnector::disconnect(conn), add = TRUE)
  q <- function(sql, ...) {
    r <- DatabaseConnector::querySql(conn, SqlRender::translate(SqlRender::render(sql, cdm = cdmDatabaseSchema,
           work = workDatabaseSchema, cohort = cohortTable, ...), targetDialect = "sql server"))
    names(r) <- tolower(names(r)); r
  }
  tid <- paste(type_ids, collapse = ","); eid <- paste(ex_types, collapse = ",")
  ppl <- q("
WITH t AS (
  SELECT c.subject_id, c.cohort_start_date AS idx,
         CASE WHEN c.cohort_definition_id IN (@eid) THEN c.cohort_definition_id - 60 ELSE c.cohort_definition_id END AS type_id
    FROM @work.@cohort c WHERE c.cohort_definition_id IN (@tid) OR c.cohort_definition_id IN (@eid)),
mx AS (SELECT MAX(observation_period_end_date) AS data_end FROM @cdm.observation_period),
dth AS (SELECT person_id, MIN(death_date) AS dd FROM @cdm.death GROUP BY person_id)
SELECT t.subject_id AS person_id, t.type_id, t.idx, op.observation_period_end_date AS obs_end,
       DATEDIFF(day, op.observation_period_start_date, t.idx) AS prior_obs_days,
       dth.dd AS death_date, mx.data_end,
       YEAR(t.idx) - p.year_of_birth AS age, p.gender_concept_id AS sex_id, p.race_concept_id AS race_id,
       (SELECT COUNT(*) FROM @cdm.visit_occurrence v WHERE v.person_id = t.subject_id
           AND v.visit_start_date >= DATEADD(day, -365, t.idx) AND v.visit_start_date < t.idx) AS prior_visits,
       (SELECT COUNT(DISTINCT co.condition_concept_id) FROM @cdm.condition_occurrence co WHERE co.person_id = t.subject_id
           AND co.condition_start_date >= DATEADD(day, -365, t.idx) AND co.condition_start_date < t.idx) AS prior_conditions
  FROM t
  JOIN @cdm.person p ON p.person_id = t.subject_id
  JOIN @cdm.observation_period op ON op.person_id = t.subject_id
       AND op.observation_period_start_date <= t.idx AND op.observation_period_end_date >= t.idx
  LEFT JOIN dth ON dth.person_id = t.subject_id
  CROSS JOIN mx;", tid = tid, eid = eid)
  cw_sql <- paste(sprintf("SELECT %d AS cid, %d AS clean", out_ids, clean), collapse = " UNION ALL ")
  ev <- q("
WITH t AS (
  SELECT c.subject_id, c.cohort_start_date AS idx FROM @work.@cohort c
   WHERE c.cohort_definition_id IN (@tid) OR c.cohort_definition_id IN (@eid)),
cw AS (@cw_sql)
SELECT t.subject_id AS person_id, o.cohort_definition_id AS outcome_cohort_id,
       MIN(CASE WHEN o.cohort_start_date > t.idx THEN o.cohort_start_date END) AS first_after,
       MAX(CASE WHEN o.cohort_start_date <= t.idx AND DATEADD(day, cw.clean, o.cohort_end_date) >= DATEADD(day, 1, t.idx) THEN 1 ELSE 0 END) AS prior_flag
  FROM t
  JOIN @work.@cohort o ON o.subject_id = t.subject_id AND o.cohort_definition_id IN (@oid)
  JOIN cw ON cw.cid = o.cohort_definition_id
 GROUP BY t.subject_id, o.cohort_definition_id;", tid = tid, eid = eid, oid = paste(out_ids, collapse = ","), cw_sql = cw_sql)

  ppl$idx <- as.Date(ppl$idx); ppl$obs_end <- as.Date(ppl$obs_end); ppl$data_end <- as.Date(ppl$data_end)
  ppl$death_date <- as.Date(ppl$death_date); ev$first_after <- as.Date(ev$first_after)
  if (!is.null(keep_ids)) ppl <- ppl[ppl$person_id %in% keep_ids, , drop = FALSE]
  data_end <- max(ppl$data_end)
  mortality_follow_up <- match.arg(mortality_follow_up)
  cov_mode <- mortality_follow_up == "coverage_date"
  if (is.null(death_coverage_date)) death_coverage_date <- max(ppl$death_date, na.rm = TRUE)   # DATA-DRIVEN coverage date
  death_coverage_date <- as.Date(death_coverage_date)
  if (cov_mode) message("[cumulative incidence] mortality followed to the death-coverage date ", as.character(death_coverage_date),
                        " (complete death capture assumed)")
  ppl$t_cens  <- as.numeric(ppl$obs_end - ppl$idx)                       # days observed after the index date
  ppl$t_death <- ifelse(is.na(ppl$death_date), Inf, as.numeric(ppl$death_date - ppl$idx))
  ppl$t_death[ppl$t_death < 0] <- Inf
  if (!is.null(.mod_ppl)) ppl <- .mod_ppl(ppl)
  ppl$idx_year <- as.numeric(format(ppl$idx, "%Y"))
  ppl$prior_obs <- pmin(pmax(ppl$prior_obs_days, 0), 365)
  coll <- function(x, min_n = 25L) { x <- as.character(x); tb <- table(x); x[x %in% names(tb)[tb < min_n]] <- "other"; factor(x) }
  ppl$sex <- coll(ppl$sex_id); ppl$race <- coll(ppl$race_id); ppl$type <- factor(ppl$type_id)

  # ---- 1b. baseline subgroup flags (memory only; same definitions as Table 1) ----------------------------------
  # Each flag is a logical column of ppl, so the bootstrap (which resamples ppl rows) carries it along. "sg_all" = every patient.
  ppl$sg_all <- TRUE
  sg_cols <- c(all = "sg_all")
  if (isTRUE(subgroups)) {
    exe <- function(sql, ...) DatabaseConnector::executeSql(conn, SqlRender::translate(SqlRender::render(sql, cdm = cdmDatabaseSchema,
             work = workDatabaseSchema, cohort = cohortTable, ...), targetDialect = "sql server"), progressBar = FALSE, reportOverallTime = FALSE)
    # descendant concept-id sets materialised once (temp-table names prefixed ci_ so they never clash with Table 1's t1_ tables)
    desc_tbl <- function(name, ancestors) exe(sprintf("
IF OBJECT_ID('tempdb..#%s') IS NOT NULL DROP TABLE #%s;
SELECT DISTINCT d.concept_id AS cid INTO #%s
  FROM @cdm.concept_ancestor ca JOIN @cdm.concept d ON d.concept_id = ca.descendant_concept_id AND d.standard_concept = 'S' AND d.invalid_reason IS NULL
 WHERE ca.ancestor_concept_id IN (%s);", name, name, name, paste(ancestors, collapse = ",")))
    desc_tbl("ci_dm",     c(201820, 442793))   # [vocab query] [DVI] Diabetes Mellitus 1890854: Diabetes mellitus + Complication due to diabetes mellitus
    desc_tbl("ci_esrd_c", 193782)              # [vocab query] [DVI] Dialysis-dependent ESRD 1889936, condition part: End-stage renal disease
    desc_tbl("ci_esrd_o", 4179226)             # [vocab query] [DVI] Dialysis-dependent ESRD 1889936, observation part: Dependence on dialysis due to ESRD
    on.exit(try(exe("DROP TABLE #ci_dm; DROP TABLE #ci_esrd_c; DROP TABLE #ci_esrd_o;"), silent = TRUE), add = TRUE, after = FALSE)
    flags <- q("
WITH t AS (
  SELECT c.subject_id AS person_id, MIN(c.cohort_start_date) AS idx FROM @work.@cohort c
   WHERE c.cohort_definition_id IN (@tid) OR c.cohort_definition_id IN (@eid) GROUP BY c.subject_id)
SELECT t.person_id,
       FLOOR(DATEDIFF(day, COALESCE(pe.birth_datetime, DATEFROMPARTS(pe.year_of_birth, COALESCE(pe.month_of_birth, 7), COALESCE(pe.day_of_birth, 1))), t.idx) / 365.25) AS age_exact,
       CASE WHEN pe.gender_concept_id = 8532 THEN 1 ELSE 0 END AS female,   -- [vocab query] 8532 FEMALE
       CASE WHEN pe.gender_concept_id = 8507 THEN 1 ELSE 0 END AS male,     -- [vocab query] 8507 MALE (other/unknown gender is in neither group)
       CASE WHEN EXISTS (SELECT 1 FROM @cdm.condition_occurrence co WHERE co.person_id = t.person_id AND co.condition_start_date <= t.idx
                           AND co.condition_concept_id IN (SELECT cid FROM #ci_dm)) THEN 1 ELSE 0 END AS dm,
       CASE WHEN EXISTS (SELECT 1 FROM @cdm.condition_occurrence co WHERE co.person_id = t.person_id AND co.condition_start_date <= t.idx
                           AND co.condition_concept_id IN (SELECT cid FROM #ci_esrd_c))
              OR EXISTS (SELECT 1 FROM @cdm.observation ob WHERE ob.person_id = t.person_id AND ob.observation_date <= t.idx
                           AND ob.observation_concept_id IN (SELECT cid FROM #ci_esrd_o)) THEN 1 ELSE 0 END AS esrd
  FROM t JOIN @cdm.person pe ON pe.person_id = t.person_id;", tid = tid, eid = eid)
    fi <- match(ppl$person_id, flags$person_id)
    ppl$sg_age65  <- !is.na(fi) & !is.na(flags$age_exact[fi]) & flags$age_exact[fi] >= 65
    ppl$sg_female <- !is.na(fi) & flags$female[fi] == 1
    ppl$sg_dm     <- !is.na(fi) & flags$dm[fi] == 1
    ppl$sg_esrd   <- !is.na(fi) & flags$esrd[fi] == 1
    # COMPLEMENTS, added 2026-11-30 so the dashboard can show each split side by side (under 65 vs 65 or older, male vs female,
    # diabetes vs none, ESRD vs none). Unknown age / gender fall in neither group of a pair; no diabetes / no ESRD = no recorded diagnosis.
    ppl$sg_age_lt65 <- !is.na(fi) & !is.na(flags$age_exact[fi]) & flags$age_exact[fi] < 65
    ppl$sg_male     <- !is.na(fi) & flags$male[fi] == 1
    ppl$sg_no_dm    <- !is.na(fi) & flags$dm[fi] == 0
    ppl$sg_no_esrd  <- !is.na(fi) & flags$esrd[fi] == 0
    sg_cols <- c(sg_cols, age65 = "sg_age65", age_lt65 = "sg_age_lt65", female = "sg_female", male = "sg_male",
                 diabetes = "sg_dm", no_diabetes = "sg_no_dm", esrd = "sg_esrd", no_esrd = "sg_no_esrd")
    message("[cumulative incidence] subgroups: ", paste(sprintf("%s n=%d", names(sg_cols)[-1], colSums(ppl[, sg_cols[-1], drop = FALSE])), collapse = ", "))
  }
  E <- matrix(Inf, nrow(ppl), length(out_ids)); P <- matrix(FALSE, nrow(ppl), length(out_ids))
  mi <- match(ev$person_id, ppl$person_id); oj <- match(ev$outcome_cohort_id, out_ids); ok <- !is.na(mi)
  E[cbind(mi[ok], oj[ok])] <- ifelse(is.na(ev$first_after[ok]), Inf, as.numeric(ev$first_after[ok] - ppl$idx[mi[ok]]))
  P[cbind(mi[ok], oj[ok])] <- ev$prior_flag[ok] == 1

  # ---- 2. estimator ---------------------------------------------------------------------------------------
  # Censoring-survival function G(t | person) fitted on the horizon's population: "ipcw" = Cox model on covariates,
  # "km" = Kaplan-Meier (no covariates; gives the Aalen-Johansen estimator). Returns list(G = function(rows, times), used).
  fit_censoring <- function(d, inpop, tcm, loss, model) {
    di <- d[inpop, , drop = FALSE]; ti <- tcm[inpop]; li <- loss[inpop]
    if (model == "ipcw" && sum(li) >= 10L && nrow(di) >= 50L) {
      terms <- c("I(age / 10)", "I(idx_year - 2000)", "log1p(prior_obs)", "log1p(prior_visits)", "log1p(prior_conditions)")
      for (f in c("sex", "race", "type")) if (nlevels(droplevels(di[[f]])) >= 2L) terms <- c(terms, f)
      di2 <- di; for (f in c("sex", "race", "type")) di2[[f]] <- droplevels(di2[[f]])
      fit <- tryCatch(suppressWarnings(survival::coxph(stats::as.formula(paste("survival::Surv(ti, li) ~", paste(terms, collapse = " + "))),
                                                        data = cbind(di2, ti = ti, li = li))),
                      error = function(e) { if (isTRUE(getOption("cif_debug"))) message("cox failed: ", conditionMessage(e)); NULL })
      if (!is.null(fit) && any(is.finite(stats::coef(fit))) && !any(is.infinite(stats::coef(fit)))) {   # aliased (NA) terms are ignored by predict()
        bh <- survival::basehaz(fit, centered = TRUE)       # baseline at the covariate means; predictions below are centred the same way
        H0 <- stats::stepfun(bh$time, c(0, bh$hazard))
        lp_all <- tryCatch(as.numeric(stats::predict(fit, newdata = { x <- d; for (f in c("sex", "race", "type")) x[[f]] <- factor(as.character(x[[f]]), levels = levels(di2[[f]])); x },
                                                   type = "lp")), error = function(e) { if (isTRUE(getOption("cif_debug"))) message("predict failed: ", conditionMessage(e)); NULL })
        if (!is.null(lp_all)) { lp_all[!is.finite(lp_all)] <- 0; lp_all <- pmin(pmax(lp_all, -20), 20)   # guard against extrapolation
          return(list(G = function(rows, times) exp(-H0(times) * exp(lp_all[rows])), used = "cox")) }
      }
    }
    km <- survival::survfit(survival::Surv(ti, li) ~ 1); S <- stats::stepfun(km$time, c(1, km$surv))
    list(G = function(rows, times) S(times), used = if (model == "ipcw") "km_fallback" else "km")
  }
  ja <- which(out_ids == ampId)   # column of the amputation outcome in E / P (competing event for ampCompeteIds)
  groups <- c(list(all = NULL), stats::setNames(as.list(type_ids), type_ids))   # all persons, then each type
  estimate <- function(d, E, P, with_diag = FALSE) {
    rows <- list(); dg <- list()
    for (h in horizons) {
      inpop0 <- as.numeric(data_end - d$idx) >= h            # indexed early enough to be observed to the horizon
      if (sum(inpop0) < 10L) next
      for (mort in c(FALSE, TRUE)) {
        if (mort && h %in% shortHorizons) next                  # short horizons: perioperative complications only (see shortHorizons)
        cov_days <- as.numeric(death_coverage_date - d$idx)
        complete_death <- mort && cov_mode                      # mortality, complete death capture assumed
        inpop <- if (complete_death) cov_days >= h else inpop0  # followed for death to the coverage date instead of to data_end
        if (sum(inpop) < 10L) next
        if (complete_death) {
          Ce <- cov_days; td <- ifelse(d$t_death <= cov_days, d$t_death, Inf)
        } else if (mort) {
          Ce <- pmax(d$t_cens, ifelse(is.finite(d$t_death), d$t_death, -Inf)); td <- d$t_death
        } else {
          # Non-death outcomes. DEATH GRACE WINDOW (study-team decision 2026-12-01): a death recorded within death_grace_days after the end
          # of the patient's observation period is an OBSERVED competing death, not loss to follow-up. Patients who were followed
          # consistently and then died at home or elsewhere otherwise drop out at their last visit and the weights hand their share to
          # survivors, undercounting death. ASSUMPTION: no unrecorded outcome occurred between the last observed day and the death.
          # A death after the horizon (or beyond the window) leaves the patient censored at observation end, as before.
          # death_grace_days = 0 reproduces the earlier behaviour exactly.
          death_ok <- is.finite(d$t_death) & d$t_death <= d$t_cens + death_grace_days & (!cov_mode | d$t_death <= cov_days)
          td <- ifelse(death_ok, d$t_death, Inf)
          Ce <- ifelse(death_ok & d$t_death > d$t_cens & d$t_death <= h, d$t_death, d$t_cens)
        }
        loss <- as.integer(Ce < pmin(td, h)); tcm <- pmax(pmin(Ce, td, h), 0.5)
        js <- if (mort) which(out_ids == mortalityId) else which(out_ids != mortalityId)
        for (model in c("ipcw", "km")) {
          cs <- if (complete_death) list(G = function(rows, times) rep(1, length(rows)), used = "none (complete death capture assumed)") else fit_censoring(d, inpop, tcm, loss, model)
          if (with_diag) {
            kn <- inpop & loss == 0L; w <- 1 / pmax(cs$G(which(kn), tcm[kn]), 1e-6)
            dg[[length(dg) + 1L]] <- data.frame(horizon_days = h, censoring_definition = if (mort) "mortality" else "outcome",
              estimator = model, model_used = cs$used, persons_in_population = sum(inpop), persons_lost_to_follow_up = sum(inpop & loss == 1L),
              weight_median = stats::median(w), weight_p99 = stats::quantile(w, trunc_pct), weight_max = max(w),
              effective_sample_size = sum(w)^2 / sum(w^2), stringsAsFactors = FALSE)
          }
          for (j in js) {
            if (h %in% shortHorizons && !(out_ids[j] %in% shortOutcomeIds)) next
            keep <- inpop & !P[, j]
            if (!any(keep)) next
            Ee <- E[, j]
            amp_comp <- !mort && out_ids[j] %in% ampCompeteIds && length(ja) == 1L
            if (mort) { delta <- ifelse(td <= h, 1L, 0L); known <- delta == 1L | Ce >= h; Tt <- ifelse(delta == 1L, td, h) }
            else {
              # Second competing event (major amputation) for the outcomes in ampCompeteIds; otherwise Ea = Inf and nothing changes.
              Ea <- if (out_ids[j] %in% ampCompeteIds && length(ja) == 1L) ifelse(E[, ja] <= d$t_cens, E[, ja], Inf) else rep(Inf, nrow(d))
              ev_in <- Ee <= pmin(td, h, Ea) & Ee <= d$t_cens             # outcome observed first (ties: outcome wins), while in the observation period
              amp_in <- !ev_in & Ea <= h & Ea <= td & Ea < Ee             # observed amputation before the outcome and not after death (ties: amputation before death)
              dth_in <- !ev_in & !amp_in & td < Ee & td <= h              # observed death before any outcome or amputation
              delta <- ifelse(ev_in, 1L, ifelse(dth_in, 2L, ifelse(amp_in, 3L, 0L))); known <- delta != 0L | Ce >= h
              Tt <- ifelse(delta == 1L, Ee, ifelse(delta == 2L, td, ifelse(delta == 3L, Ea, h)))
            }
            idxk <- which(keep & known)
            w <- numeric(nrow(d)); w[idxk] <- 1 / pmax(cs$G(idxk, Tt[idxk]), 1e-6)
            cap <- stats::quantile(w[idxk], trunc_pct); w[w > cap] <- cap
            for (g in names(groups)) for (k in seq_along(sg_cols)) {
              m <- keep & d[[sg_cols[k]]] & (is.null(groups[[g]]) | d$type_id == (if (is.null(groups[[g]])) 0 else groups[[g]]))
              sw <- sum(w[m])
              rows[[length(rows) + 1L]] <- c(type_id = if (g == "all") all_id else as.numeric(g), subgroup = k, outcome_id = out_ids[j], horizon_days = h,
                estimator = if (model == "ipcw") 1 else 0, persons_in_population = sum(m), persons_known_status = sum(m & known),
                events_outcome_observed = sum(m & delta == 1L), events_death_observed = sum(m & delta == 2L), events_amp_observed = if (amp_comp) sum(m & delta == 3L) else NA_real_,
                f1 = if (sw > 0) sum(w[m & delta == 1L]) / sw else NA_real_, f2 = if (sw > 0) sum(w[m & delta == 2L]) / sw else NA_real_,
                f3 = if (amp_comp && sw > 0) sum(w[m & delta == 3L]) / sw else NA_real_,
                f0 = if (sw > 0) sum(w[m & delta == 0L]) / sw else NA_real_)
            }
          }
        }
      }
    

      # ---- COHORT-BASED (complete-case) estimator, estimator code 2 ------------------------------------------------
      # The comparison the study team asked for, computed HERE (not by CohortIncidence) so that ALL deaths are counted: CohortIncidence ends
      # each patient's time at risk at the end of their observation period, so it can never count a death recorded afterwards, whatever the
      # death cohort holds (checked in its SQL, 2026-11-20). Population = the cohort rule: >= max(h, 365) days of observation after the index date, OR
      # death within that many days (death table, any date). No censoring and no weights: events / patients at risk (new-onset at-risk as above).
      # Outcome events are those recorded during observation; "died without the outcome" = death (any date) with no recorded outcome.
      h_pop <- max(h, 365)         # the cohort rule needs >= 365 d of observation (or death) even for the 30- and 90-day horizons
      pop_c <- (d$t_cens >= h_pop) | (d$t_death <= h_pop)
      dead_c <- is.finite(d$t_death) & d$t_death <= h
      for (j in seq_along(out_ids)) {
        if (h %in% shortHorizons && !(out_ids[j] %in% shortOutcomeIds)) next
        keep_c <- pop_c & !P[, j]
        if (!any(keep_c)) next
        is_mort <- out_ids[j] == mortalityId
        ev_c <- if (is_mort) dead_c else (is.finite(E[, j]) & E[, j] <= h)
        amp_comp <- !is_mort && out_ids[j] %in% ampCompeteIds && length(ja) == 1L
        ap_c <- if (amp_comp) (is.finite(E[, ja]) & E[, ja] <= h & E[, ja] <= d$t_cens & !(ev_c & E[, j] <= E[, ja])) else rep(FALSE, nrow(d))   # amputation first (ties: outcome wins)
        dw_c <- if (is_mort) rep(FALSE, nrow(d)) else (dead_c & !ev_c & !ap_c)
        for (g in names(groups)) for (k in seq_along(sg_cols)) {
          m <- keep_c & d[[sg_cols[k]]] & (is.null(groups[[g]]) | d$type_id == (if (is.null(groups[[g]])) 0 else groups[[g]]))
          n_c <- sum(m); if (n_c == 0L) next
          f1 <- sum(m & ev_c & !ap_c) / n_c; f2 <- sum(m & dw_c) / n_c; f3 <- if (amp_comp) sum(m & ap_c) / n_c else NA_real_
          rows[[length(rows) + 1L]] <- c(type_id = if (g == "all") all_id else as.numeric(g), subgroup = k, outcome_id = out_ids[j], horizon_days = h,
            estimator = 2, persons_in_population = n_c, persons_known_status = n_c,
            events_outcome_observed = sum(m & ev_c & !ap_c), events_death_observed = sum(m & dw_c), events_amp_observed = if (amp_comp) sum(m & ap_c) else NA_real_,
            f1 = f1, f2 = f2, f3 = f3, f0 = 1 - f1 - f2 - ifelse(is.na(f3), 0, f3))
        }
      }
    }
    list(cif = do.call(rbind, rows), diag = if (with_diag) do.call(rbind, dg) else NULL)
  }
  main <- estimate(ppl, E, P, with_diag = TRUE)
  cif <- as.data.frame(main$cif); key <- function(x) paste(x$type_id, x$subgroup, x$outcome_id, x$horizon_days, x$estimator)
  message("[cumulative incidence] point estimates done; bootstrap B = ", B, " ...")
  set.seed(seed)
  boots <- vector("list", B)
  for (b in seq_len(B)) {
    ix <- sample.int(nrow(ppl), replace = TRUE)
    boots[[b]] <- as.data.frame(estimate(ppl[ix, , drop = FALSE], E[ix, , drop = FALSE], P[ix, , drop = FALSE])$cif)
    if (b %% 25L == 0L) message("   bootstrap ", b, "/", B)
  }
  if (B >= 2L) {
    bk <- do.call(rbind, lapply(boots, function(x) cbind(key = key(x), x[, c("f1", "f2", "f3", "f0")])))
    qs <- function(v) if (all(is.na(v))) c(NA_real_, NA_real_) else stats::quantile(v, c(0.025, 0.975), na.rm = TRUE, names = FALSE)
    ci <- do.call(rbind, lapply(split(bk[, c("f1", "f2", "f3", "f0")], bk$key), function(x) c(qs(x$f1), qs(x$f2), qs(x$f3), qs(x$f0))))
    colnames(ci) <- c("f1_lcl", "f1_ucl", "f2_lcl", "f2_ucl", "f3_lcl", "f3_ucl", "f0_lcl", "f0_ucl")
    cif <- cbind(cif, ci[match(key(cif), rownames(ci)), , drop = FALSE])
  } else {
    cif[, c("f1_lcl", "f1_ucl", "f2_lcl", "f2_ucl", "f3_lcl", "f3_ucl", "f0_lcl", "f0_ucl")] <- NA_real_
  }

  # ---- 3. suppression + tidy output ---------------------------------------------------------------------
  sup <- function(n) n > 0 & n < minCellCount
  mort_row <- cif$outcome_id == mortalityId
  s1 <- sup(cif$events_outcome_observed); s2 <- sup(cif$events_death_observed) & !mort_row; sp <- cif$persons_in_population < minCellCount
  amp_row <- !is.na(cif$events_amp_observed); s3 <- amp_row & sup(cif$events_amp_observed)   # amputation-as-competing-event rows only (repeat LER)
  # complementary suppression for subgroup rows: the complement (matching all-patient row minus the subgroup) must not be 1-4
  base_key <- function(x) paste(x$type_id, x$outcome_id, x$horizon_days, x$estimator)
  ai <- match(base_key(cif), base_key(cif[cif$subgroup == 1, ])); ab <- cif[cif$subgroup == 1, ][ai, ]
  is_sg <- cif$subgroup != 1
  c_n <- ab$persons_in_population - cif$persons_in_population
  c_e <- ab$events_outcome_observed - cif$events_outcome_observed
  c_d <- ab$events_death_observed - cif$events_death_observed
  sp <- sp | (is_sg & (is.na(c_n) | sup(c_n)))
  s1 <- s1 | (is_sg & (is.na(c_e) | sup(c_e)))
  s2 <- s2 | (is_sg & !mort_row & (is.na(c_d) | sup(c_d)))
  c_a <- ab$events_amp_observed - cif$events_amp_observed
  s3 <- s3 | (is_sg & amp_row & (is.na(c_a) | sup(c_a)))
  res <- data.frame(type_id = cif$type_id, subgroup = names(sg_cols)[cif$subgroup], outcome_id = cif$outcome_id, horizon_days = cif$horizon_days,
    estimator = c("km", "ipcw", "cohort")[cif$estimator + 1L],
    persons_in_population = ifelse(sp, -minCellCount, cif$persons_in_population),
    persons_known_status = ifelse(sp | sup(cif$persons_known_status) | (is_sg & sup(ab$persons_known_status - cif$persons_known_status)),
                                  -minCellCount, cif$persons_known_status),
    events_outcome_observed = ifelse(s1 | sp, -minCellCount, cif$events_outcome_observed),
    events_death_observed = ifelse(mort_row, 0L, ifelse(s2 | sp, -minCellCount, cif$events_death_observed)),
    events_amputation_observed = ifelse(amp_row, ifelse(s3 | sp, -minCellCount, cif$events_amp_observed), NA),
    cif_outcome = cif$f1, cif_outcome_lcl = cif$f1_lcl, cif_outcome_ucl = cif$f1_ucl,
    cif_death_without_outcome = ifelse(mort_row, NA, cif$f2), cif_death_without_outcome_lcl = ifelse(mort_row, NA, cif$f2_lcl),
    cif_death_without_outcome_ucl = ifelse(mort_row, NA, cif$f2_ucl),
    cif_amputation_without_outcome = cif$f3, cif_amputation_without_outcome_lcl = cif$f3_lcl, cif_amputation_without_outcome_ucl = cif$f3_ucl,
    cif_neither = cif$f0, cif_neither_lcl = cif$f0_lcl, cif_neither_ucl = cif$f0_ucl, stringsAsFactors = FALSE)
  b1 <- s1 | sp; b2 <- (s2 | sp) & !mort_row; b3 <- (s3 | sp) & amp_row
  res[b1, c("cif_outcome", "cif_outcome_lcl", "cif_outcome_ucl")] <- NA
  res[b2, c("cif_death_without_outcome", "cif_death_without_outcome_lcl", "cif_death_without_outcome_ucl")] <- NA
  res[b3, c("cif_amputation_without_outcome", "cif_amputation_without_outcome_lcl", "cif_amputation_without_outcome_ucl")] <- NA
  res[b1 | b2 | b3, c("cif_neither", "cif_neither_lcl", "cif_neither_ucl")] <- NA     # 'neither' = 1 - F1 - F2 would reveal a blanked one
  dgn <- main$diag
  dgn$persons_lost_to_follow_up <- ifelse(sup(dgn$persons_lost_to_follow_up), -minCellCount, dgn$persons_lost_to_follow_up)
  settings <- data.frame(setting = c("bootstrap_resamples", "seed", "weight_truncation_percentile", "censoring_covariates", "population",
                                     "censoring_definition", "data_end_date", "minCellCount", "mortality_follow_up", "death_coverage_date", "subgroups",
                                     "death_grace_days"),
    value = c(B, seed, trunc_pct, "age, sex, race, index year, index type, log1p(prior observation days, capped 365), log1p(visits in prior 365 d), log1p(distinct conditions in prior 365 d)",
              "first LER in CLTI, indexed >= horizon days before the CDM's last observation end (administrative restriction)",
              "end of the observation period containing the index date; recorded deaths after it count only for the mortality outcome",
              as.character(data_end), minCellCount, mortality_follow_up,
              if (cov_mode) as.character(death_coverage_date) else "",
              if (length(sg_cols) > 1L) "age >= 65 / < 65, female / male, diabetes / none, dialysis-dependent ESRD / none (agg_cif_subgroups.csv; complementary suppression vs all patients)" else "none",
              paste0(death_grace_days, " (non-death outcomes: a death within this many days after observation ends counts as an observed competing death)")),
    stringsAsFactors = FALSE)
  dir.create(rin, recursive = TRUE, showWarnings = FALSE)
  res_sg <- res[res$subgroup != "all", , drop = FALSE]
  res <- res[res$subgroup == "all", setdiff(names(res), "subgroup"), drop = FALSE]   # agg_cif.csv keeps its original columns and rows
  utils::write.csv(res, file.path(rin, "agg_cif.csv"), row.names = FALSE, na = "")
  if (nrow(res_sg)) utils::write.csv(res_sg, file.path(rin, "agg_cif_subgroups.csv"), row.names = FALSE, na = "")
  utils::write.csv(dgn, file.path(rin, "agg_cif_diagnostics.csv"), row.names = FALSE)
  utils::write.csv(settings, file.path(rin, "agg_cif_settings.csv"), row.names = FALSE)
  message("[cumulative incidence] Wrote agg_cif.csv (", nrow(res), " rows)",
          if (nrow(res_sg)) paste0(", agg_cif_subgroups.csv (", nrow(res_sg), " rows)") else "", ", agg_cif_diagnostics.csv, agg_cif_settings.csv")
  invisible(list(cif = res, cif_subgroups = res_sg, diagnostics = dgn))
}
