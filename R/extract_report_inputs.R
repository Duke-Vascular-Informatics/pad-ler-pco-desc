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
#   agg_cohort_attrition.csv          CohortGenerator cg_cohort_attrition.csv (eligibility flow; Strategus-censored)
#   agg_cohort_inclusion.csv          cg_cohort_inclusion.csv (rule names for the flow; no data values)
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
#   agg_database_meta_data.csv        one row of CDM source metadata for the report's Supplemental Table S1:
#                                     cdm_holder (REDUCED to the organisation; the raw field is
#                                     "<organisation> - <named steward> - <email>"), release dates, CDM and
#                                     vocabulary versions, latest observation end date. CDM source name,
#                                     abbreviation, description and documentation references are NOT copied.
#   _report_config.yaml               project_name, cdm_database_name, min_cell_count_applied
#                                     (the threshold Strategus applied; the PRCC export refuses to package without it)
#
# Everything above is Strategus's own minCellCount-suppressed output. There is no
# row-level or PHI content to filter and no custom step in this study.
# =============================================================================

#' Reduce a cdm_source.cdm_holder value to the organisation name only.
#' Keeps the text before the first " - " (or en/em dash) and drops any token containing "@";
#' NA/empty gives "Not recorded". KEEP IN SYNC with reduce_cdm_holder() in
#' duke-prcc-deploy/common/lib/export_content_scan.R and .cdm_holder_org() in pad-ler-pco-desc-report.
.cdm_holder_org <- function(x) {
  x <- as.character(x)
  org <- trimws(sub("\\s+[-\u2013\u2014]\\s+.*$", "", x))
  out <- vapply(org, function(v) {
    if (is.na(v)) return(NA_character_)
    toks <- strsplit(v, "\\s+")[[1]]
    trimws(paste(toks[!grepl("@", toks, fixed = TRUE)], collapse = " "))
  }, character(1), USE.NAMES = FALSE)
  out[is.na(out) | !nzchar(out)] <- "Not recorded"
  out
}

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
  copy_input(file.path(cg_dir, "cg_cohort_attrition.csv"),              "agg_cohort_attrition.csv")  # eligibility flow (incl. the 365-day follow-up-or-death rule)
  copy_input(file.path(cg_dir, "cg_cohort_inclusion.csv"),              "agg_cohort_inclusion.csv")  # names of the inclusion rules behind that flow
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

  # CDM source metadata for Supplemental Table S1: an explicit field allow-list, holder reduced.
  if (!is.null(db_meta)) {
    keep <- intersect(c("cdm_holder", "source_release_date", "cdm_release_date", "cdm_version",
                        "vocabulary_version", "max_obs_period_end_date"), names(db_meta))
    meta_out <- db_meta[1, keep, drop = FALSE]
    if ("cdm_holder" %in% names(meta_out)) meta_out$cdm_holder <- .cdm_holder_org(meta_out$cdm_holder)
    utils::write.csv(meta_out, file.path(report_inputs_dir, "agg_database_meta_data.csv"), row.names = FALSE)
  } else {
    message("[extract] missing (skipped): database_meta_data.csv")
  }

  # Minimum prior observation required of index patients, read from the index cohort's own definition so the report
  # states the rule actually applied (0 = no minimum; changed from 365 on 2026-11-17). NA if the JSON is not found.
  prior_days <- tryCatch(as.integer(jsonlite::fromJSON("inst/cohorts/9100301.json", simplifyVector = FALSE)$PrimaryCriteria$ObservationWindow$PriorDays),
                         error = function(e) NA_integer_)
  # Phenotype version + fingerprint of the cohort definition files actually used (R/phenotype_manifest.R; no database, no PHI),
  # joined to the hand-edited inst/phenotype_status.yaml so the report can state which phenotypes ran and their validation status.
  pheno_version <- NA_character_; pheno_fp <- NA_character_; pheno_round <- NA_character_
  if (file.exists(file.path("R", "phenotype_manifest.R")) && file.exists(file.path("inst", "phenotype_status.yaml"))) {
    source(file.path("R", "phenotype_manifest.R"))
    pm <- phenotype_manifest(); ps <- yaml::read_yaml(file.path("inst", "phenotype_status.yaml"))
    utils::write.csv(pm, file.path(report_inputs_dir, "agg_phenotype_manifest.csv"), row.names = FALSE)
    utils::write.csv(phenotype_group_table(pm, ps), file.path(report_inputs_dir, "agg_phenotype_status.csv"), row.names = FALSE)
    pheno_version <- ps$phenotype_version; pheno_fp <- phenotype_fingerprint(pm); pheno_round <- ps$validation_round
  } else message("[extract] phenotype manifest/status not found (skipped)")
  yaml::write_yaml(
    list(project_name = "pad-ler-pco-desc",
         cdm_database_name = cdm_database_name,
         min_cell_count_applied = as.integer(min_cell_count),
         min_prior_observation_days = prior_days,
         phenotype_version = pheno_version, phenotype_fingerprint = pheno_fp, phenotype_validation_round = pheno_round),
    file.path(report_inputs_dir, "_report_config.yaml"))

  message("[extract] Wrote report inputs to ", report_inputs_dir)
  invisible(report_inputs_dir)
}
