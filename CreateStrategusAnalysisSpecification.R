################################################################################
# CreateStrategusAnalysisSpecification.R  —  PIPELINE STEP 1
#
# PURPOSE
#   Build the Strategus (v1.5.0) analysis specification for pad-ler-pco-desc:
#   descriptive characterization of perioperative complications (PCO) after
#   lower extremity revascularization (LER). FIRST SLICE ONLY: the five LER
#   index cohorts (all / open / endovascular / hybrid / unspecified modality)
#   and a Table 1 (baseline characterization) for each. The PCO OUTCOME
#   cohorts (legacy cohorts/outcome_*.sql) are NOT yet ported - see
#   TODO [OUTCOMES] below.
#
# INPUTS   inst/Cohorts.csv, inst/cohorts/<id>.json, inst/sql/sql_server/<id>.sql
# OUTPUT   inst/padLerPcoDescAnalysisSpecification.json (read by StrategusCodeToRun.R)
#
# PIPELINE
#   0  scripts/render_cohort_sql.R   -> inst/sql/sql_server/*.sql
#   1  THIS SCRIPT                   -> inst/padLerPcoDescAnalysisSpecification.json
#   2  StrategusCodeToRun.R          -> Strategus::execute()
#
# BEFORE EDITING: read docs/STRATEGUS_CONVENTIONS.md in strategus-study-template.
#   Characterization 3.0.1 needs the attr_reason VARCHAR(200) patch after every
#   renv::restore() (conventions s1.1). Exactly ONE CharacterizationModule
#   specification (s2.2). includeRiskFactors/Dechallenge/CaseSeries stay FALSE (s2).
#
# COHORT ROLES (all in the reserved local id block, conventions s6; ledger row
#   for 9100301-9100399 must be claimed in the template's conventions s6.1):
#   9100301 all LER index; 9100302 open (OLER + SUPRA-OLER); 9100303 endovascular
#   only; 9100304 hybrid; 9100305 unspecified modality. 302-305 partition 301.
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

# Target cohorts: the overall LER index plus its four mutually exclusive subtypes.
targetIds <- c(9100301L, 9100302L, 9100303L, 9100304L, 9100305L)
stopifnot(all(targetIds %in% cohortDefinitionSet$cohortId))

# TODO [OUTCOMES]: port the PCO outcome cohorts (30d complications: MI, stroke,
#   VTE, wound complication, reintervention, amputation, readmission, mortality
#   ...) from the legacy cohorts/outcome_*.sql per CHECKLIST Path B (triage each
#   against CIRCE_ESCAPE_HATCH s1 first). Until then this spec is Table-1-only.

# ==============================================================================
# 2. CohortGenerator
# ==============================================================================
cg <- CohortGeneratorModule$new()
cohortDefinitionShared <- cg$createCohortSharedResourceSpecifications(cohortDefinitionSet)
cohortGeneratorSpecs   <- cg$createModuleSpecifications(generateStats = TRUE)

# ==============================================================================
# 3. CohortDiagnostics (analytic cohorts only; s3: inclusion stats stay FALSE)
# ==============================================================================
cd <- CohortDiagnosticsModule$new()
cohortDiagnosticsSpecs <- cd$createModuleSpecifications(
  cohortIds                         = targetIds,
  runInclusionStatistics            = FALSE,  # s3 - schemas containing a backslash break it
  runIncludedSourceConcepts         = TRUE,
  runOrphanConcepts                 = TRUE,
  runBreakdownIndexEvents           = TRUE,   # shows which codes drive each index cohort
  runVisitContext                   = TRUE,
  runIncidenceRate                  = FALSE,  # redundant with CohortIncidence once outcomes exist
  runCohortRelationship             = TRUE,
  runTemporalCohortCharacterization = TRUE,   # Table 1 source for this slice (5 cohorts only; s3.1 warns it is the slowest step)
  minCharacterizationMean           = 0.01
)

# ==============================================================================
# 4. Characterization: DEFERRED until outcomes exist
# ==============================================================================
# CharacterizationModule 3.0.1 cannot be built with zero outcomes (it requires
# outcomeIds and outcomeWashoutDays of equal, non-zero length - confirmed
# 2026-11-16), and a placeholder outcome would emit meaningless rows. Table 1 for
# this slice therefore comes from CohortDiagnostics' temporal characterization
# (section 3). TODO [OUTCOMES]: once the PCO outcome cohorts exist add exactly ONE
# CharacterizationModule specification (conventions s2.2) with
# includeTargetBaseline = TRUE and includeRiskFactors/Dechallenge/CaseSeries = FALSE.

# ==============================================================================
# 5. Assemble and save
# ==============================================================================
analysisSpecifications <- Strategus::createEmptyAnalysisSpecifications() |>
  Strategus::addSharedResources(cohortDefinitionShared) |>
  Strategus::addModuleSpecifications(cohortGeneratorSpecs) |>
  Strategus::addModuleSpecifications(cohortDiagnosticsSpecs)

ParallelLogger::saveSettingsToJson(analysisSpecifications,
  file.path("inst", paste0(studyName, "AnalysisSpecification.json")))
message("Wrote inst/", studyName, "AnalysisSpecification.json")
