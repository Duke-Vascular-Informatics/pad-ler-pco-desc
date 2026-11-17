# =============================================================================
# R/extract_report_inputs.R — the EXTRACT half of the report pipeline
#
# PURPOSE
#   Copies the aggregate CSVs the manuscript report needs out of Strategus's own
#   results tree into <output_dir>/report_inputs/, and writes _report_config.yaml.
#   Never opens a database connection: CharacterizationModule and
#   CohortIncidenceModule already write aggregate, minCellCount-suppressed CSVs
#   (small cells are censored with a negative sentinel), so this only copies and
#   renames. The report repo (pad-ler-pco-desc-report) reads ONLY these files.
#
#     Strategus::execute() -> <results_dir>/strategusOutput/<Module>/*.csv
#       -> extract_report_inputs() -> <output_dir>/report_inputs/*.csv + yaml
#       -> pad-ler-pco-desc-report (files only: no DB, no VPN, no credentials)
#
# OUTPUTS (all under <output_dir>/report_inputs/)
#   agg_cohort_count.csv              CohortGenerator cg_cohort_count.csv
#   agg_cohort_names.csv              cohort_definition_id + cohort_name ONLY, taken
#                                     from cg_cohort_definition.csv (the full file
#                                     embeds every cohort's JSON and SQL - not copied)
#   agg_target_settings.csv           Characterization c_target_settings.csv; maps
#                                     characterization_target_id -> target cohort id
#   agg_attrition.csv                 c_attrition.csv
#   agg_covariate_ref.csv             c_covariate_ref.csv
#   agg_target_covariates.csv         c_target_covariates.csv            (Table 1, binary)
#   agg_target_covariates_continuous.csv   c_target_covariates_continuous.csv (Table 1, continuous)
#   agg_time_to_event.csv             c_time_to_event.csv
#   agg_incidence_summary.csv         CohortIncidence ci_incidence_summary.csv
#   agg_outcome_def.csv / agg_tar_def.csv / agg_target_def.csv   ci_*_def.csv
#   _report_config.yaml               project_name, cdm_database_name, min_cell_count_applied
#                                     (the threshold Strategus applied; the PRCC export refuses to package without it)
#
# Everything above is Strategus's own minCellCount-suppressed output. There is no
# row-level or PHI content to filter and no custom step in this study.
# =============================================================================

#' Read a CSV if it exists, else NULL.
read_if_exists <- function(path) {
  if (file.exists(path)) utils::read.csv(path, stringsAsFactors = FALSE, check.names = FALSE) else NULL
}

#' Extract the report's input artifacts from a Strategus results directory.
#'
#' @param results_dir Per-database results folder Strategus::execute() wrote to
#'   (contains strategusOutput/).
#' @param output_dir Study output folder; report_inputs/ is created under it.
#' @param min_cell_count The minCellCount Strategus was run with; recorded in
#'   _report_config.yaml so the report can state it.
#' @return Invisibly, the path to report_inputs/.
extract_report_inputs <- function(results_dir = "results/Synthea OMOP",
                                  output_dir = "output",
                                  min_cell_count = 5L) {

  strategus_dir <- file.path(results_dir, "strategusOutput")
  if (!dir.exists(strategus_dir)) {
    stop("[extract] No strategusOutput/ under '", results_dir, "'. Run the analysis first.")
  }
  report_inputs_dir <- file.path(output_dir, "report_inputs")
  dir.create(report_inputs_dir, recursive = TRUE, showWarnings = FALSE)

  cg_dir <- file.path(strategus_dir, "CohortGeneratorModule")
  c_dir  <- file.path(strategus_dir, "CharacterizationModule")
  ci_dir <- file.path(strategus_dir, "CohortIncidenceModule")
  dm_dir <- file.path(strategus_dir, "DatabaseMetaData")

  copy_input <- function(src, dst_name) {
    if (file.exists(src)) {
      file.copy(src, file.path(report_inputs_dir, dst_name), overwrite = TRUE)
    } else {
      message("[extract] missing (skipped): ", src)
    }
  }

  copy_input(file.path(cg_dir, "cg_cohort_count.csv"),                  "agg_cohort_count.csv")
  copy_input(file.path(c_dir,  "c_target_settings.csv"),                "agg_target_settings.csv")
  copy_input(file.path(c_dir,  "c_attrition.csv"),                      "agg_attrition.csv")
  copy_input(file.path(c_dir,  "c_covariate_ref.csv"),                  "agg_covariate_ref.csv")
  copy_input(file.path(c_dir,  "c_target_covariates.csv"),              "agg_target_covariates.csv")
  copy_input(file.path(c_dir,  "c_target_covariates_continuous.csv"),   "agg_target_covariates_continuous.csv")
  copy_input(file.path(c_dir,  "c_time_to_event.csv"),                  "agg_time_to_event.csv")
  copy_input(file.path(ci_dir, "ci_incidence_summary.csv"),             "agg_incidence_summary.csv")
  copy_input(file.path(ci_dir, "ci_outcome_def.csv"),                   "agg_outcome_def.csv")
  copy_input(file.path(ci_dir, "ci_tar_def.csv"),                       "agg_tar_def.csv")
  copy_input(file.path(ci_dir, "ci_target_def.csv"),                    "agg_target_def.csv")

  # Cohort names only - NOT the whole cg_cohort_definition.csv (embeds JSON/SQL).
  defs <- read_if_exists(file.path(cg_dir, "cg_cohort_definition.csv"))
  if (!is.null(defs)) {
    utils::write.csv(defs[, c("cohort_definition_id", "cohort_name")],
                     file.path(report_inputs_dir, "agg_cohort_names.csv"), row.names = FALSE)
  } else {
    message("[extract] missing (skipped): cg_cohort_definition.csv")
  }

  db_meta <- read_if_exists(file.path(dm_dir, "database_meta_data.csv"))
  cdm_database_name <- if (!is.null(db_meta)) db_meta$cdm_source_name[1] else NA_character_

  yaml::write_yaml(
    list(project_name = "pad-ler-pco-desc",
         cdm_database_name = cdm_database_name,
         min_cell_count_applied = as.integer(min_cell_count)),
    file.path(report_inputs_dir, "_report_config.yaml"))

  message("[extract] Wrote report inputs to ", report_inputs_dir)
  invisible(report_inputs_dir)
}
