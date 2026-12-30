# =============================================================================
# StrategusCodeToRun.R — DEVCONTAINER runner (synthetic pre-flight, NOT Duke)
#
# Purpose: run inst/padLerPcoDescAnalysisSpecification.json (the five LER index
#          cohorts + CohortDiagnostics Table 1) against the pad-ler-synth CDM
#          overlay `pad_ler_cdm_shared` in the omop-dev dev container.
# Synthetic row counts are pipeline checks, never study results. The real run
# happens on Duke PRCC via the bundle built by ../duke-prcc-deploy (not from here).
#
# Prerequisites: dev container; renv restored (Strategus 1.5.0, Characterization
#   3.0.1 patch per STRATEGUS_CONVENTIONS s1.1); `Rscript scripts/render_cohort_sql.R`
#   then `Rscript CreateStrategusAnalysisSpecification.R`.
# Usage: docker exec -e IN_DEV_CONTAINER=true -w /workspace/pad-ler-pco-desc \
#          omop_dev-devcontainer-1 Rscript StrategusCodeToRun.R
# =============================================================================
library(Strategus)
Sys.setenv("_JAVA_OPTIONS" = "-Xmx4g")  # FeatureExtraction/Andromeda need heap headroom
Sys.setenv("VROOM_THREADS" = 1)
Sys.setenv(DATABASECONNECTOR_JAR_FOLDER = file.path(getwd(), "drivers", "jdbc-runtime"))


# ========== START OF SITE INPUTS =============================================

# Two-part "database.schema" form required — on this SQL Server instance,
# CohortGenerator misreads a bare schema name as the database name otherwise.
# The CDM schema defaults to the view-overlay pad_ler_cdm_shared, which
# unifies the pad_ler synthetic clinical tables with the shared omop_vocab
# (Strategus::createCdmExecutionSettings has no separate vocabulary-schema arg).
cdmDatabaseSchema  <- paste0(Sys.getenv("OMOP_DATABASE"), ".",
                             Sys.getenv("OMOP_CDM_SCHEMA_OVERRIDE", unset = "pad_ler_cdm_shared"))
workDatabaseSchema <- paste0(Sys.getenv("OMOP_DATABASE"), ".",
                             Sys.getenv("OMOP_RESULTS_SCHEMA_OVERRIDE", unset = "pad_ler_ldl_desc_results"))

databaseName    <- Sys.getenv("OMOP_CDM_DATABASE_NAME", unset = "DevContainerSyntheaPadLer")
outputLocation  <- file.path(getwd(), "results")   # gitignored
minCellCount    <- 5
cohortTableName <- "pad_ler_pco_desc"  # unique across studies sharing the results schema

connectionDetails <- DatabaseConnector::createConnectionDetails(
  dbms     = "sql server",
  server   = Sys.getenv("OMOP_SERVER", unset = Sys.getenv("MSSQL_HOST", unset = "mssql_dev")),
  user     = Sys.getenv("MSSQL_USER", unset = "sa"),
  password = Sys.getenv("MSSQL_SA_PASSWORD"),
  extraSettings = paste0(
    "database=", Sys.getenv("OMOP_DATABASE"),
    ";trustServerCertificate=true",
    ";portNumber=", Sys.getenv("MSSQL_PORT", unset = "1433"),
    ";socketTimeout=0",
    ";queryTimeout=0"
  )
)

# Connection smoke test — fail fast with a clear message before Strategus starts.
conn <- DatabaseConnector::connect(connectionDetails)
DatabaseConnector::querySql(conn, "SELECT 1 AS ok;")
DatabaseConnector::disconnect(conn)
message("Connection preflight passed: ", databaseName)
specPath <- "inst/padLerPcoDescAnalysisSpecification.json"
if (!file.exists(specPath)) stop("*** ", specPath, " not found. Run CreateStrategusAnalysisSpecification.R first ***")
analysisSpecifications <- ParallelLogger::loadSettingsFromJson(fileName = specPath)

dir.create(file.path(outputLocation, databaseName), recursive = TRUE, showWarnings = FALSE)
executionSettings <- Strategus::createCdmExecutionSettings(
  workDatabaseSchema = workDatabaseSchema,
  cdmDatabaseSchema  = cdmDatabaseSchema,
  cohortTableNames   = CohortGenerator::getCohortTableNames(cohortTable = cohortTableName),
  workFolder         = file.path(outputLocation, databaseName, "strategusWork"),
  resultsFolder      = file.path(outputLocation, databaseName, "strategusOutput"),
  minCellCount       = minCellCount
)
ParallelLogger::saveSettingsToJson(executionSettings, file.path(outputLocation, databaseName, "executionSettings.json"))

# The later operation rule runs row by row for rare diagnoses unless its operations are found
# first (HADES workaround HW-018). Strategus passes each cohort's SQL through this option.
source("R/later_operation_sql.R")
options(strategus.cohortSqlOptimizationFunction = speed_up_later_operation_rule)
Strategus::execute(analysisSpecifications = analysisSpecifications,
                   executionSettings      = executionSettings,
                   connectionDetails      = connectionDetails)

# ---- Extract report inputs ---------------------------------------------------
# Copies Strategus's own aggregate (minCellCount-suppressed) CSVs into
# output/report_inputs/ for the sibling pad-ler-pco-desc-report repo. No DB access.
source("R/extract_index_dates.R")
source("R/extract_excluded_followup.R")
source("R/extract_vascular_followup.R")
source("R/extract_prior_observation.R")
source("R/extract_index_los.R")
source("R/extract_table1.R")
source("R/extract_cumulative_incidence.R")
source("R/extract_report_inputs.R")
extract_report_inputs(results_dir = file.path(outputLocation, databaseName),
                      output_dir = "output", min_cell_count = minCellCount)
# The one small aggregate query: first/last index-procedure date per index cohort (study period for the report).
extract_index_dates(connectionDetails = connectionDetails, workDatabaseSchema = workDatabaseSchema,
                    cohortTable = cohortTableName, cohortIds = c(9100301, 9100302, 9100303, 9100304, 9100305),
                    output_dir = "output", minCellCount = minCellCount)
# Aggregate description of the patients excluded for incomplete follow-up (counts, follow-up bins/percentiles,
# still-under-observation vs lost). No person-level rows leave SQL.
extract_excluded_followup(connectionDetails = connectionDetails, cdmDatabaseSchema = cdmDatabaseSchema,
                          workDatabaseSchema = workDatabaseSchema, cohortTable = cohortTableName,
                          excludedIds = 9100361:9100365, output_dir = "output", minCellCount = minCellCount)

# Who followed these patients up: no documented visit (lost by the system) vs visits but none with a vascular surgery
# provider (lost by the vascular team), for the analyzed patients and for the excluded ones lost before the data cut-off.
extract_vascular_followup(connectionDetails = connectionDetails, cdmDatabaseSchema = cdmDatabaseSchema,
                          workDatabaseSchema = workDatabaseSchema, cohortTable = cohortTableName,
                          indexIds = 9100301:9100305, excludedIds = 9100361:9100365,
                          vascularSpecialtyConceptIds = 38004496,   # [vocab query] Medicare Specialty "Vascular Surgery" (catalog provider_specialty_vascular_surgery)
                          output_dir = "output", minCellCount = minCellCount)

# How much observation preceded the index procedure (the cohorts require none): size of the "new to the system" group.
extract_prior_observation(connectionDetails = connectionDetails, cdmDatabaseSchema = cdmDatabaseSchema,
                          workDatabaseSchema = workDatabaseSchema, cohortTable = cohortTableName,
                          indexIds = 9100301:9100305, output_dir = "output", minCellCount = minCellCount)

# PRIMARY outcome analysis: competing-risk cumulative incidence with IPCW for loss to follow-up (person-level work stays in
# memory; only aggregates are written). The CohortIncidence tables are the cohort-based comparison. B = bootstrap resamples.
extract_cumulative_incidence(connectionDetails = connectionDetails, cdmDatabaseSchema = cdmDatabaseSchema,
                             workDatabaseSchema = workDatabaseSchema, cohortTable = cohortTableName,
                             indexIds = 9100301:9100305, excludedIds = 9100361:9100365, mortalityId = 9100310L,
                             output_dir = "output", minCellCount = minCellCount, B = 100L)

# Patients whose SSI or dehiscence does not count because it followed a later major operation (days 1 to 90 and 1 to 365).
source("R/later_operation_effect.R")
write_later_operation_effect(connectionDetails, cdmDatabaseSchema, workDatabaseSchema, cohortTableName, targetId = 9100301,
                             outcomes = c("Surgical site infection" = 9100315L, "Wound dehiscence" = 9100316L),
                             windows = c(90L, 365L), output_dir = "output", minCellCount = minCellCount)

# Length of stay of the index hospitalization (perioperative outcome), aggregated in SQL; study patients only.
extract_index_los(connectionDetails = connectionDetails, cdmDatabaseSchema = cdmDatabaseSchema,
                  workDatabaseSchema = workDatabaseSchema, cohortTable = cohortTableName,
                  indexIds = 9100301:9100305, excludedIds = 9100361:9100365, output_dir = "output", minCellCount = minCellCount)

# Table 1: demographics + diabetes / ESRD / CAD / CLTI presentation by index type (aggregated in SQL; study patients only).
extract_table1(connectionDetails = connectionDetails, cdmDatabaseSchema = cdmDatabaseSchema,
               workDatabaseSchema = workDatabaseSchema, cohortTable = cohortTableName,
               indexIds = 9100301:9100305, excludedIds = 9100361:9100365, output_dir = "output", minCellCount = minCellCount)

message("[run] Complete. Results: ", file.path(outputLocation, databaseName, "strategusOutput"))
