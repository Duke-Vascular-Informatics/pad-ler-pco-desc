################################################################################
# CreateStrategusAnalysisSpecification.R  —  PIPELINE STEP 1
#
# PURPOSE
#   Build the Strategus (v1.5.0) analysis specification for pad-ler-pco-desc:
#   descriptive characterization of perioperative complications (PCO) after
#   lower extremity revascularization (LER).
#     - 5 LER index cohorts: all / open (OLER + SUPRA-OLER) / endovascular only /
#       hybrid / unspecified modality (302-305 partition 301)
#     - 14 PCO outcome cohorts (ported from legacy cohorts/outcome_*.sql, concept
#       sets taken from the authoritative [DVI] ATLAS sets, Rule 1 Tier 1b)
#     - Table 1 (Characterization target baseline + CohortDiagnostics),
#       cumulative incidence at 30 / 90 / 365 days (CohortIncidence)
#   DEFERRED legacy outcomes (NOT ported, see inst/Cohorts.csv notes / README):
#     cardiovascular mortality, wound healing, functional status decline, return to
#     work, non-home discharge (hand-authored SQL -> circe escape hatch), and the
#     related/unrelated readmission split.
#
# ELIGIBILITY (added 2026-11-17): every index cohort requires (>= 365 d observation after the index date OR death within
#   365 d). NO minimum PRIOR observation (study team, 2026-11-17: include patients not previously known to the system
#   who present and go to the OR the same day; 'first' LER = first recorded in the data, and baseline history may be empty). Patients lost to follow-up alive before day 365 are excluded; early deaths are
#   kept (circe inclusion rule; validated against direct SQL on the synthetic CDM). Loss to follow-up inside the 365-day
#   window is therefore zero by construction, and death is handled as a competing event via the composite cohorts.
#
# INPUTS   inst/Cohorts.csv, inst/cohorts/<id>.json, inst/sql/sql_server/<id>.sql
# OUTPUT   inst/padLerPcoDescAnalysisSpecification.json (read by StrategusCodeToRun.R)
#
# PIPELINE  0 scripts/render_cohort_sql.R -> 1 THIS SCRIPT -> 2 StrategusCodeToRun.R
#
# BEFORE EDITING: read docs/STRATEGUS_CONVENTIONS.md (strategus-study-template).
#   Characterization 3.0.1 needs the attr_reason VARCHAR(200) patch after every
#   renv::restore() (s1.1). Exactly ONE CharacterizationModule specification (s2.2);
#   includeRiskFactors/Dechallenge/CaseSeries stay FALSE (s2).
#
# COHORT ID BLOCK 9100301-9100399 (conventions s6; ledger row still to be claimed):
#   9100301-305 targets (371-375 = 3-year and 381-385 = 5-year follow-up variants, 361-365 excluded, 341-353 composites); 9100310 all-cause mortality; 9100311 MI; 9100312 stroke;
#   9100313 heart failure; 9100314 VTE; 9100315 SSI; 9100316 wound dehiscence;
#   9100317 major amputation; 9100318 minor amputation; 9100319 repeat LER;
#   9100320 inpatient admission (readmission); 9100321 depression; 9100322 chronic
#   pain; 9100323 impaired ambulation.
################################################################################
library(dplyr)
library(Strategus)

studyName <- "padLerPcoDesc"

# ==============================================================================
# 1. Cohort definitions (packageName = NULL: repo is source()d, not installed)
# ==============================================================================
cohortDefinitionSet <- CohortGenerator::getCohortDefinitionSet(
  settingsFileName = "inst/Cohorts.csv",
  jsonFolder       = "inst/cohorts",
  sqlFolder        = "inst/sql/sql_server",
  packageName      = NULL
)
if (any(duplicated(cohortDefinitionSet$cohortId))) stop("*** duplicate cohort IDs ***")

# ---- Hand-authored death cohorts (circe escape hatch; docs/CIRCE_ESCAPE_HATCH.md) ---------------------------------
# 9100310 (all-cause death) and its 13 competing-event composites 9100341-9100353 read the death table directly, because death is
# recorded from outside the encounter stream and a circe cohort can only use deaths inside an observation period (about half of
# first-year deaths on Duke fall outside). Their JSON files are PLACEHOLDERS; the authoritative SQL is applied by
# R/generate_death_cohorts.R BETWEEN the two Strategus stages. Guard 1: fail if a CirceR re-render clobbered the SQL.
handAuthoredIds <- c(9100310L, 9100341L:9100353L)
for (hid in handAuthoredIds) {
  sqlPath <- file.path("inst", "sql", "sql_server", paste0(hid, ".sql"))
  if (!file.exists(sqlPath)) stop("*** ", sqlPath, " is missing: hand-authored, restore it from git (do not regenerate). ***")
  sqlText <- readLines(sqlPath, warn = FALSE)
  if (!any(grepl("DEATH_FROM_DEATH_TABLE", sqlText, fixed = TRUE)))
    stop("*** ", sqlPath, " lost its DEATH_FROM_DEATH_TABLE logic (overwritten by a CirceR re-render?). Restore from git. ***")
  if (any(grepl("@outcome_cohort_id", sqlText, fixed = TRUE))) stop("*** ", sqlPath, " references @outcome_cohort_id; use @target_cohort_id. ***")
}
message("[spec] Sentinel guard passed for ", length(handAuthoredIds), " hand-authored death cohorts.")

targetIds  <- c(9100301L, 9100302L, 9100303L, 9100304L, 9100305L)
outcomeIds <- c(9100310L:9100323L)   # contiguous block, all authored in this repo
# Competing-mortality composites: "<outcome> or death" for each outcome except death itself (id = outcome id + 30).
# They feed CohortIncidence ONLY (not Characterization/Diagnostics): persons who died WITHOUT the outcome in a window
# = persons with (outcome or death) - persons with the outcome, at the same clean window. See inst/Cohorts.csv.
compositeIds <- setdiff(outcomeIds, 9100310L) + 30L
# Excluded-patient counterparts of the index cohorts (id + 60): patients removed by the follow-up rule. Generated by
# CohortGenerator only (not analysed); R/extract_excluded_followup.R describes their observed follow-up.
excludedIds <- targetIds + 60L
# Long-follow-up horizon variants of the index cohorts (added 2026-11-19): same CLTI/age/modality rules but the follow-up
# rule requires >= 1095 d (3 y) or >= 1825 d (5 y) of observation after the index date, or death within that window.
# They feed CohortIncidence ONLY, each at its own long time-at-risk (a target analysed over a window longer than its
# guaranteed follow-up would count unobserved time as event-free, s8). Nested populations: 5y within 3y within 1y.
targetIds3y <- targetIds + 70L   # 9100371-375
targetIds5y <- targetIds + 80L   # 9100381-385
stopifnot(all(c(targetIds, outcomeIds, compositeIds, excludedIds, targetIds3y, targetIds5y) %in% cohortDefinitionSet$cohortId))

# Time-at-risk windows after the index procedure (day 0 = index, so day 1 onward
# excludes the index procedure itself). 30d = standard perioperative window.
timeAtRisks <- tibble(
  label           = c("1 to 30d", "1 to 90d", "1 to 365d"),
  riskWindowStart = c(1, 1, 1),
  startAnchor     = rep("cohort start", 3),
  riskWindowEnd   = c(30, 90, 365),
  endAnchor       = rep("cohort start", 3)
)

# CohortIncidence time-at-risk windows: the three above for the 1-year cohorts, plus 1 to 1095 d (3 y) and 1 to 1825 d
# (5 y) for the long-follow-up cohorts. Characterization keeps using `timeAtRisks` (1-year cohorts only).
timeAtRisksCI <- bind_rows(timeAtRisks, tibble(
  label           = c("1 to 3y (1095d)", "1 to 5y (1825d)"),
  riskWindowStart = c(1, 1),
  startAnchor     = rep("cohort start", 2),
  riskWindowEnd   = c(1095, 1825),
  endAnchor       = rep("cohort start", 2)))

# ---- Prior-history exclusion ("new-onset" outcomes) ---------------------------------------------
# DELIBERATE DEVIATION from conventions s9 (cleanWindow = 0). s9 is right for a descriptive "what share of
# this cohort had X" table; this study instead reports NEW-ONSET events, so a patient who already had the
# outcome before the index procedure must not be counted as a postoperative event nor stay in the at-risk
# denominator. CohortIncidence implements this through cleanWindow: each outcome episode is extended
# forward by cleanWindow days, the overlap with the time-at-risk is removed, and a person needs >= 1 day of
# time at risk left to be counted at risk (see ?CohortIncidence::executeAnalysis). So a prior outcome within
# cleanWindow days of the TAR start (day 1) removes that person from that outcome's analysis. The cohort
# definitions themselves are unchanged (event cohorts, Limit All).
#   365   acute events: an earlier episode within a year is treated as carry-over / follow-up coding, but an
#         event after a year free of it is a genuinely new event (e.g. a new MI years after an old one).
#   36500 prevalent/chronic conditions (~100 years = any recorded history in the observation window):
#         heart failure, depression, chronic pain, impaired ambulation are new-onset only if never before
#         recorded. (Not larger: SQL Server DATEADD overflows near 274 years before the 1753 date floor.)
#   0     events that cannot or should not be washed out: death (once), repeat LER and inpatient
#         readmission (recurrent by definition; the index procedure/admission is day 0, outside the TAR).
# The denominator therefore DIFFERS per outcome (PERSONS_AT_RISK is outcome-specific); the report shows the
# at-risk N in every cell. Characterization's outcomeWashoutDays is left at 0 (its time-to-event output is
# not used in the report, and it intentionally shows pre-index events).
outcomeCleanWindow <- tibble::tribble(
  ~outcomeCohortId, ~cleanWindow,
  9100310L,         0L,       # all-cause mortality: terminal
  9100311L,         365L,     # myocardial infarction
  9100312L,         365L,     # stroke
  9100313L,         36500L,   # heart failure (chronic)
  9100314L,         365L,     # venous thromboembolism
  9100315L,         365L,     # surgical site infection
  9100316L,         365L,     # wound dehiscence
  9100317L,         365L,     # major lower extremity amputation
  9100318L,         365L,     # minor lower extremity amputation
  9100319L,         0L,       # repeat LER: recurrent by definition
  9100320L,         0L,       # inpatient readmission: recurrent by definition
  9100321L,         36500L,   # depression (chronic)
  9100322L,         36500L,   # chronic pain (chronic)
  9100323L,         36500L    # impaired ambulation (chronic)
)
stopifnot(setequal(outcomeCleanWindow$outcomeCohortId, outcomeIds))

outcomeList <- cohortDefinitionSet %>%
  filter(.data$cohortId %in% outcomeIds) %>%
  transmute(outcomeCohortId = cohortId, outcomeCohortName = cohortName) %>%
  left_join(outcomeCleanWindow, by = "outcomeCohortId")
stopifnot(!anyNA(outcomeList$cleanWindow))

# CohortIncidence outcomes = the 14 outcomes + 13 composites; a composite uses the SAME clean window as its outcome so
# both are evaluated on the same at-risk population (otherwise the subtraction above would be meaningless).
compositeList <- cohortDefinitionSet %>%
  filter(.data$cohortId %in% compositeIds) %>%
  transmute(outcomeCohortId = cohortId, outcomeCohortName = cohortName, baseId = cohortId - 30L) %>%
  left_join(select(outcomeList, baseId = outcomeCohortId, cleanWindow), by = "baseId") %>%
  select(-baseId)
stopifnot(!anyNA(compositeList$cleanWindow))
ciOutcomeList <- bind_rows(outcomeList, compositeList)

# ==============================================================================
# 2. CohortGenerator
# ==============================================================================
cg <- CohortGeneratorModule$new()
cohortDefinitionShared <- cg$createCohortSharedResourceSpecifications(cohortDefinitionSet)
cohortGeneratorSpecs   <- cg$createModuleSpecifications(generateStats = TRUE)

# ==============================================================================
# 3. CohortDiagnostics (analytic cohorts only; s3)
# ==============================================================================
cd <- CohortDiagnosticsModule$new()
cohortDiagnosticsSpecs <- cd$createModuleSpecifications(
  # 9100310 is excluded: its JSON is a placeholder, so concept-level diagnostics would describe the wrong cohort (conventions s3.2).
  cohortIds                         = c(targetIds, setdiff(outcomeIds, 9100310L)),
  runInclusionStatistics            = FALSE,  # s3 - schemas containing a backslash break it
  runIncludedSourceConcepts         = TRUE,
  runOrphanConcepts                 = TRUE,
  runBreakdownIndexEvents           = TRUE,   # shows which codes drive each index cohort
  runVisitContext                   = TRUE,
  runIncidenceRate                  = FALSE,  # CohortIncidence covers this
  runCohortRelationship             = TRUE,
  runTemporalCohortCharacterization = FALSE,  # s3.1 - slowest sub-analysis; Characterization gives Table 1
  minCharacterizationMean           = 0.01
)

# ==============================================================================
# 4. Characterization: ONE specification (s2.2). Table 1 = target baseline.
# ==============================================================================
ch <- CharacterizationModule$new()
characterizationSpecs <- ch$createModuleSpecifications(
  targetIds                     = targetIds,
  outcomeIds                    = outcomeList$outcomeCohortId,
  minPriorObservation           = 0,
  outcomeWashoutDays            = rep(0, nrow(outcomeList)),
  riskWindowStart               = timeAtRisks$riskWindowStart,
  startAnchor                   = timeAtRisks$startAnchor,
  riskWindowEnd                 = timeAtRisks$riskWindowEnd,
  endAnchor                     = timeAtRisks$endAnchor,
  minCharacterizationMean       = 0.01,
  includeTargetBaseline         = TRUE,
  includeTimeToEvent            = TRUE,       # all outcomes are circe cohorts, none hand-authored (s3.2)
  includeRiskFactors            = FALSE,      # s2 - SQL Server IFNULL bug
  includeDechallengeRechallenge = FALSE,      # s2
  includeCaseSeries             = FALSE       # s2
)

# ==============================================================================
# 5. CohortIncidence: cumulative incidence per target x outcome x TAR
#    NOTE s8: CohortIncidenceModule does not censor at death/observation end.
# ==============================================================================
ci <- CohortIncidenceModule$new()
targetList <- lapply(c(targetIds, targetIds3y, targetIds5y), function(id) CohortIncidence::createCohortRef(
  id = id, name = cohortDefinitionSet$cohortName[cohortDefinitionSet$cohortId == id]))
outcomeDefs <- lapply(seq_len(nrow(ciOutcomeList)), function(i) CohortIncidence::createOutcomeDef(
  id = i, name = ciOutcomeList$outcomeCohortName[i],
  cohortId = ciOutcomeList$outcomeCohortId[i], cleanWindow = ciOutcomeList$cleanWindow[i]))
tars <- lapply(seq_len(nrow(timeAtRisksCI)), function(i) CohortIncidence::createTimeAtRiskDef(
  id = i, startWith = gsub("cohort ", "", timeAtRisksCI$startAnchor[i]),
  endWith = gsub("cohort ", "", timeAtRisksCI$endAnchor[i]),
  startOffset = timeAtRisksCI$riskWindowStart[i], endOffset = timeAtRisksCI$riskWindowEnd[i]))
irDesign <- CohortIncidence::createIncidenceDesign(
  targetDefs = targetList, outcomeDefs = outcomeDefs, tars = tars,
  analysisList = list(
    # 1-year cohorts x 30/90/365 d
    CohortIncidence::createIncidenceAnalysis(targets = targetIds, outcomes = seq_len(nrow(ciOutcomeList)), tars = 1:3),
    # 3-year cohorts x 1-1095 d; 5-year cohorts x 1-1825 d
    CohortIncidence::createIncidenceAnalysis(targets = targetIds3y, outcomes = seq_len(nrow(ciOutcomeList)), tars = 4L),
    CohortIncidence::createIncidenceAnalysis(targets = targetIds5y, outcomes = seq_len(nrow(ciOutcomeList)), tars = 5L)),
  strataSettings = CohortIncidence::createStrataSettings(byYear = FALSE, byGender = FALSE, byAge = FALSE))  # s8.1
cohortIncidenceSpecs <- ci$createModuleSpecifications(irDesign = irDesign$toList())

# ==============================================================================
# 6. Assemble and save
# ==============================================================================
analysisSpecifications <- Strategus::createEmptyAnalysisSpecifications() |>
  Strategus::addSharedResources(cohortDefinitionShared) |>
  Strategus::addModuleSpecifications(cohortGeneratorSpecs) |>
  Strategus::addModuleSpecifications(cohortDiagnosticsSpecs) |>
  Strategus::addModuleSpecifications(characterizationSpecs) |>
  Strategus::addModuleSpecifications(cohortIncidenceSpecs)

ParallelLogger::saveSettingsToJson(analysisSpecifications,
  file.path("inst", paste0(studyName, "AnalysisSpecification.json")))
message("Wrote inst/", studyName, "AnalysisSpecification.json")
