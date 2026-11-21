# =============================================================================
# R/phenotype_manifest.R: fingerprint the cohort definitions that were actually used, and join them to inst/phenotype_status.yaml
#
# phenotype_manifest(cohort_dir): one row per inst/cohorts/<id>.json: id, name (from inst/Cohorts.csv), role (by id block), json_md5 (first 10 hex of the file's md5),
#   n_concept_sets. md5 is a change detector, not a security measure. No database access, no PHI.
# phenotype_group_table(manifest, status): one row per group in the status file with its cohort ids, a group fingerprint (md5 of its members' hashes) and its status.
# phenotype_fingerprint(manifest): one 10-hex fingerprint for the whole set; changes whenever ANY cohort definition file changes.
# =============================================================================
phenotype_role <- function(id) ifelse(id >= 9100301 & id <= 9100305, "index", ifelse(id >= 9100310 & id <= 9100323, "outcome",
  ifelse(id >= 9100341 & id <= 9100353, "outcome-or-death composite", ifelse(id >= 9100361 & id <= 9100365, "excluded (follow-up)",
  ifelse(id >= 9100371 & id <= 9100385, "3- or 5-year follow-up variant", "other")))))
phenotype_manifest <- function(cohort_dir = file.path("inst", "cohorts"), cohorts_csv = file.path("inst", "Cohorts.csv")) {
  f <- list.files(cohort_dir, pattern = "^[0-9]+\\.json$", full.names = TRUE)
  if (!length(f)) stop("no cohort JSON files in ", cohort_dir)
  id <- as.integer(sub("\\.json$", "", basename(f))); md5 <- substr(unname(tools::md5sum(f)), 1, 10)
  nm <- NA_character_; if (file.exists(cohorts_csv)) { cc <- utils::read.csv(cohorts_csv, stringsAsFactors = FALSE); nm <- cc$cohort_name[match(id, cc$cohort_id)] }
  ncs <- vapply(f, function(p) length(jsonlite::fromJSON(paste(readLines(p, warn = FALSE), collapse = "\n"), simplifyVector = FALSE)$ConceptSets), integer(1))
  m <- data.frame(cohort_id = id, name = nm, role = phenotype_role(id), json_md5 = md5, n_concept_sets = as.integer(ncs), stringsAsFactors = FALSE)
  m[order(m$cohort_id), ]
}
phenotype_fingerprint <- function(manifest) substr(unname(tools::md5sum(tmp <- {t <- tempfile(); writeLines(paste(manifest$cohort_id, manifest$json_md5), t); t})), 1, 10)
phenotype_group_table <- function(manifest, status) {
  g <- status$groups
  do.call(rbind, lapply(g, function(x) {
    ids <- as.integer(unlist(x$cohort_ids)); h <- manifest$json_md5[match(ids, manifest$cohort_id)]
    fp <- if (all(is.na(h))) NA_character_ else { t <- tempfile(); writeLines(paste(ids, h), t); substr(unname(tools::md5sum(t)), 1, 10) }
    data.frame(group_id = x$id, label = x$label, cohort_ids = paste(ids, collapse = " "), n_cohorts = length(ids), source = x$source,
               status = x$status, fingerprint = fp, validation_variable = if (is.null(x$validation_variable)) "" else x$validation_variable,
               validation_stat = if (is.null(x$validation_stat)) "" else x$validation_stat, note = if (is.null(x$note)) "" else x$note, stringsAsFactors = FALSE)
  }))
}
