# ==============================================================================
# count_cohorts_table1.R
# Purpose : Generate the four PCO LER index cohorts (all / open / endo / hybrid)
#           with CohortGenerator, report counts, and build a first Table 1 with
#           FeatureExtraction::createTable1(). Aggregate output only (no PHI).
# Inputs  : inst/Cohorts.csv, inst/cohorts/*.json (circe JSON, [DVI] ATLAS sets)
# Outputs : output/pco_cohort_counts.csv, output/pco_table1.csv
# Notes   : Interim runner until the full Strategus spec exists. Run from the
#           repo root inside the dev container with an renv that has
#           CohortGenerator + FeatureExtraction (e.g. pad-ler-ldl-desc's).
#           SYNTHETIC data only -> counts are pipeline checks, not results.
# ==============================================================================
suppressMessages({library(CohortGenerator); library(FeatureExtraction); library(dplyr)})
root <- Sys.getenv("PCO_ROOT", "/workspace/pad-ler-pco-desc")
db   <- Sys.getenv("OMOP_DATABASE")
cdmSchema  <- paste0(db, ".", Sys.getenv("OMOP_CDM_SCHEMA_OVERRIDE", "pad_ler_ldl_cdm_shared"))
workSchema <- paste0(db, ".", Sys.getenv("OMOP_RESULTS_SCHEMA_OVERRIDE", "pad_ler_ldl_desc_results"))
cohortTable <- "pad_ler_pco_desc"
cd <- DatabaseConnector::createConnectionDetails(dbms = "sql server",
  pathToDriver = file.path(root, "drivers/jdbc-runtime"),
  server = Sys.getenv("MSSQL_HOST", "mssql_dev"), user = Sys.getenv("MSSQL_USER", "sa"),
  password = Sys.getenv("MSSQL_SA_PASSWORD"),
  extraSettings = paste0("database=", db, ";trustServerCertificate=true;portNumber=", Sys.getenv("MSSQL_PORT", "1433")))
# Build definitions from circe JSON (SQL is rendered by CirceR here, as Strategus would)
defs <- CohortGenerator::getCohortDefinitionSet(settingsFileName = file.path(root, "inst/Cohorts.csv"),
  jsonFolder = file.path(root, "inst/cohorts"), sqlFolder = file.path(root, "inst/sql/sql_server"),
  packageName = NULL, warnOnMissingJson = FALSE)
tn <- CohortGenerator::getCohortTableNames(cohortTable)
CohortGenerator::createCohortTables(connectionDetails = cd, cohortDatabaseSchema = workSchema, cohortTableNames = tn, incremental = FALSE)
CohortGenerator::generateCohortSet(connectionDetails = cd, cdmDatabaseSchema = cdmSchema,
  cohortDatabaseSchema = workSchema, cohortTableNames = tn, cohortDefinitionSet = defs, incremental = FALSE)
counts <- CohortGenerator::getCohortCounts(connectionDetails = cd, cohortDatabaseSchema = workSchema, cohortTable = tn$cohortTable)
counts <- left_join(counts, defs[, c("cohortId", "cohortName")], by = "cohortId")
print(counts)
dir.create(file.path(root, "output"), showWarnings = FALSE)
write.csv(counts, file.path(root, "output/pco_cohort_counts.csv"), row.names = FALSE)
# Table 1 per cohort (aggregated covariates; small cells >0 are shown, suppress <5 before egress)
t1 <- lapply(counts$cohortId[counts$cohortEntries > 0], function(id) {
  cov <- FeatureExtraction::getDbCovariateData(connectionDetails = cd, cdmDatabaseSchema = cdmSchema,
    cohortTable = tn$cohortTable, cohortDatabaseSchema = workSchema, cohortIds = id, aggregated = TRUE,
    covariateSettings = FeatureExtraction::createTable1CovariateSettings())
  tb <- FeatureExtraction::createTable1(cov, output = "one column"); names(tb)[2] <- "pct"; tb$cohortId <- id; tb })
write.csv(bind_rows(t1), file.path(root, "output/pco_table1.csv"), row.names = FALSE)
