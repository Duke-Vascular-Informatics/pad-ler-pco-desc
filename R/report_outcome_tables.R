# =============================================================================
# R/report_outcome_tables.R
#
# PURPOSE
# -------
# Generates a Word (.docx) manuscript report containing three outcome tables
# for the PAD LER PCO descriptive study:
#   Table 1 — Group A: Major Medical Outcomes
#   Table 2 — Group B: Limb-Related Outcomes
#   Table 3 — Group C: Quality of Life Outcomes
#
# Each table has five columns:
#   1. Variable Name        — short outcome label
#   2. Variable Description — clinical definition and scope
#   3. OMOP Concept Mapping — table(s) queried and key concept IDs
#   4. Validation Level     — OHDSI PL ID / local catalog ID / Neither
#   5. Data Availability    — likelihood that required data are not in standard
#                             OMOP CDM (may require Clarity or unstructured EHR)
#
# OUTPUT
# ------
#   <config$output_folder>/{project}_outcome_tables_{YYYYMMDD}.docx
#
# CALLED BY
# ---------
#   workflow/08_run_analysis_and_manuscript_report.R (run_word_report block)
#   or sourced directly for standalone report generation.
# =============================================================================

# -----------------------------------------------------------------------------
# Helper — build a flextable from a data frame with standard outcome table
# formatting: bold header, alternating row shading, word-wrap in all cells,
# fixed column widths proportional to content.
# Caption is rendered as a "Table caption" paragraph above the table via
# body_add_par(), matching the convention in report_prognostic.R.
# -----------------------------------------------------------------------------
make_outcome_flextable <- function(df) {

  # Column widths in inches (must sum to <= 6.5 for US letter portrait margins)
  col_widths <- c(
    "Variable Name"        = 1.0,
    "Variable Description" = 1.7,
    "OMOP Concept Mapping" = 1.8,
    "Validation Level"     = 1.1,
    "OMOP Completeness"    = 0.9
  )

  ft <- flextable::flextable(df) |>

    # ----- Column widths ---------------------------------------------------
    flextable::width(j = names(col_widths), width = col_widths) |>

    # ----- Header formatting -----------------------------------------------
    flextable::bold(part = "header") |>
    flextable::bg(part = "header", bg = "#1F3864") |>         # dark navy
    flextable::color(part = "header", color = "white") |>
    flextable::align(part = "header", align = "center") |>
    flextable::fontsize(part = "header", size = 9) |>

    # ----- Body formatting -------------------------------------------------
    flextable::fontsize(part = "body", size = 8) |>
    flextable::align(part = "body", align = "left") |>
    flextable::valign(part = "body", valign = "top") |>
    flextable::padding(part = "body",
                       padding.top    = 3,
                       padding.bottom = 3,
                       padding.left   = 4,
                       padding.right  = 4) |>

    # ----- Alternating row shading -----------------------------------------
    flextable::bg(i = seq(1, nrow(df), 2), bg = "#F5F5F5", part = "body") |>
    flextable::bg(i = seq(2, nrow(df), 2), bg = "#FFFFFF", part = "body") |>

    # ----- Validation Level colour coding ----------------------------------
    # Green  = OHDSI PL;  Blue = local library;  Yellow = neither
    flextable::bg(
      i    = grepl("^OHDSI PL", df[["Validation Level"]]),
      j    = "Validation Level",
      bg   = "#C6EFCE",
      part = "body") |>
    flextable::bg(
      i    = grepl("^Local", df[["Validation Level"]]),
      j    = "Validation Level",
      bg   = "#BDD7EE",
      part = "body") |>
    flextable::bg(
      i    = df[["Validation Level"]] == "Neither",
      j    = "Validation Level",
      bg   = "#FFEB9C",
      part = "body") |>

    # ----- OMOP Completeness colour coding ------------------------------------
    # High coverage = green; Moderate = yellow; Low coverage = red
    flextable::bg(
      i    = grepl("^High", df[["OMOP Completeness"]]),
      j    = "OMOP Completeness",
      bg   = "#C6EFCE",
      part = "body") |>
    flextable::bg(
      i    = grepl("^Moderate", df[["OMOP Completeness"]]),
      j    = "OMOP Completeness",
      bg   = "#FFEB9C",
      part = "body") |>
    flextable::bg(
      i    = grepl("^Low", df[["OMOP Completeness"]]),
      j    = "OMOP Completeness",
      bg   = "#FFC7CE",
      part = "body") |>

    # ----- Borders ---------------------------------------------------------
    flextable::border_outer(
      border = officer::fp_border(color = "#2F5496", width = 1.5)) |>
    flextable::border_inner_h(
      border = officer::fp_border(color = "#BFBFBF", width = 0.5)) |>
    flextable::border_inner_v(
      border = officer::fp_border(color = "#BFBFBF", width = 0.5)) |>
    flextable::set_table_properties(width = 1, layout = "autofit")

  ft
}


# =============================================================================
# TABLE 1 — Group A: Major Medical Outcomes
# =============================================================================
table1_data <- data.frame(
  `Variable Name` = c(
    "All-Cause Mortality",
    "Cardiovascular Mortality",
    "Myocardial Infarction",
    "Stroke with Residual Deficit",
    "Acute Heart Failure",
    "Venous Thromboembolism"
  ),

  `Variable Description` = c(
    # All-cause mortality
    "Death from any cause. Cohort entry = death date from OMOP death table; no cause filter required.",
    # CV mortality
    "Death from a cardiovascular or vascular cause: ischemic heart disease, PAD, aortic disease, or cardiac arrhythmia. Cause_concept_id is frequently NULL in EHR-based OMOP instances.",
    # MI
    "New acute MI (STEMI or NSTEMI) recorded as a condition occurrence. All MI subtypes via ancestor rollup.",
    # Stroke
    "Stroke with documented residual neurological deficit (hemiplegia, aphasia, ataxia, paralytic syndrome). Excludes acute CVA without coded sequelae.",
    # HF
    "Acute decompensated heart failure. All subtypes (systolic, diastolic, HFpEF, HFrEF, acute/chronic) via ancestor rollup.",
    # VTE
    "Deep vein thrombosis (lower limb) or pulmonary embolism. Two SNOMED ancestors required; no single broad DVT ancestor exists in this vocabulary build."
  ),

  `OMOP Concept Mapping` = c(
    # All-cause mortality
    "death table\nNo concept filter",
    # CV mortality
    "death table\nAncestors: 4185932 (IHD); 317309 (PAD); 4079750 (aortic disease); 313217 (AF/flutter)",
    # MI
    "condition_occurrence\nAncestor: 4329847",
    # Stroke
    "condition_occurrence\nAncestor: 434056 (late effects CVD)",
    # HF
    "condition_occurrence\nAncestor: 316139",
    # VTE
    "condition_occurrence\nAncestors: 440417 (PE); 43531681 (DVT lower limb)"
  ),

  `Validation Level` = c(
    "OHDSI PL #25\nLocal: all_cause_mortality",
    "Local: ischemic_heart_disease\n(pending verification)",
    "OHDSI PL #71\nLocal: myocardial_infarction",
    "OHDSI PL #70",
    "OHDSI PL #68\nLocal: heart_failure",
    "OHDSI PL #247"
  ),

  `OMOP Completeness` = c(
    "High",
    "Low\nCause of death field rarely populated; may require death certificate linkage",
    "High",
    "Moderate\nSequelae coding (I69.x) inconsistent; may need Clarity rehabilitation notes",
    "High",
    "High"
  ),

  check.names = FALSE,
  stringsAsFactors = FALSE
)

names(table1_data) <- c(
  "Variable Name", "Variable Description",
  "OMOP Concept Mapping", "Validation Level", "OMOP Completeness"
)


# =============================================================================
# TABLE 2 — Group B: Limb-Related Outcomes
# =============================================================================
table2_data <- data.frame(
  `Variable Name` = c(
    "Major Amputation",
    "Minor Amputation",
    "Wound Complication",
    "Wound Healing",
    "Reintervention",
    "Loss of Ambulation",
    "Chronic Pain"
  ),

  `Variable Description` = c(
    # Major amputation
    "Lower extremity amputation proximal to the ankle: AKA, BKA, through-knee, hip disarticulation, supramalleolar/ankle disarticulation, hemipelvectomy.",
    # Minor amputation
    "Lower extremity amputation at or distal to the ankle: toe, ray, TMA, forefoot, midfoot, Chopart, Lisfranc, Syme/Pirogoff.",
    # Wound complication
    "Post-operative wound infection or dehiscence: superficial, deep incisional, or organ-space SSI. Excludes obstetric and corneal transplant infections.",
    # Wound healing
    "Transition from WIfI wound grade 1 (minor tissue loss) to WIfI grade 0 (healed) as documented in structured clinical assessment. No direct OMOP coding; WIfI grade requires Clarity wound care flowsheet extraction.",
    # Reintervention
    "Repeat lower extremity revascularization: open bypass or endovascular angioplasty/stenting. Tibial/peroneal endovascular concept coverage requires additional curation.",
    # Ambulatory status
    "Documented ambulatory deficit or mobility impairment in the observation table. OR logic across four SNOMED concepts: walking aid use, abnormal gait, walking disability, difficulty walking.",
    # Chronic pain
    "Chronic pain condition: post-amputation pain, ischemic rest pain, neuropathic pain. Ancestor rollup includes 'Chronic pain following amputation' as a confirmed descendant."
  ),

  `OMOP Concept Mapping` = c(
    # Major amputation
    "procedure_occurrence\nAncestors: 4195136 (AKA); 4338257 (BKA); 4143795 (through-knee); 4242396 (hip disartic.); 4264289 (ankle disartic.); 36675618 (hemipelvectomy)",
    # Minor amputation
    "procedure_occurrence\nAncestors: 4108565 (foot, 55 desc.); 4169822 (Syme); 2006242 (ICD9 84.14); 2105451 (CPT 27888)",
    # Wound complication
    "condition_occurrence\nAncestor: 4334801 (SSI)\nExclusions: 4062133 (obstetric); 725618-725621 (corneal)",
    # Wound healing
    "No OMOP standard concept\nWIfI grade 0/1 transition requires Clarity wound care flowsheet extraction.\nNot capturable from standard CDM tables.",
    # Reintervention
    "procedure_occurrence\nAncestors: 4236706 (arterial bypass LE); 4049546 (SFA angioplasty)",
    # Ambulatory status
    "observation\nAncestors: 4012645 (walking aid); 437643 (abnormal gait); 439405 (walking disability); 36714126 (difficulty walking)",
    # Chronic pain
    "condition_occurrence\nAncestor: 436096\nKey descendant: 37155938 (pain after amputation)"
  ),

  `Validation Level` = c(
    "Local: major_amputation",
    "Local: minor_amputation",
    "Local: surgical_site_infection",
    "Neither",
    "Local: oler_procedure",
    "Local: ambulatory_deficit",
    "Neither"
  ),

  `OMOP Completeness` = c(
    "High",
    "High",
    "Moderate\nSSI ~30-50% sensitivity from claims alone; may need Clarity wound/culture records",
    "Low\nNo standard OMOP coding; requires Clarity wound flowsheet or dedicated PRO instrument",
    "Moderate\nOMOP may only capture procedures discretely performed at Duke",
    "Moderate\nObservation table coverage source-dependent; may need Clarity nursing/PT notes",
    "Moderate\nUndercoded in surgical data; may need Clarity pain management notes or drug_exposure proxy"
  ),

  check.names = FALSE,
  stringsAsFactors = FALSE
)

names(table2_data) <- c(
  "Variable Name", "Variable Description",
  "OMOP Concept Mapping", "Validation Level", "OMOP Completeness"
)


# =============================================================================
# TABLE 3 — Group C: Quality of Life Outcomes
# =============================================================================
table3_data <- data.frame(
  `Variable Name` = c(
    "Depression",
    "Functional Status Decline",
    "Vascular Readmission",
    "Non-Vascular Readmission",
    "Non-Home Discharge",
    "Return to Work"
  ),

  `Variable Description` = c(
    # Depression
    "New depressive disorder diagnosis after index revascularization. OHDSI PL #199 covers MDD specifically; ancestor approach (440383) is broader, capturing dysthymia and related subtypes.",
    # Functional status
    "Decline in Barthel Index or Katz ADL score recorded in the OMOP measurement table. Requires pre- and post-procedure score comparison. Coverage depends on ETL extraction of structured assessment scores.",
    # Related readmission
    "Inpatient admission with at least one condition occurrence within the PAD/vascular concept hierarchy (SNOMED 317309, 190 descendants). Captures vascular disease- or complication-driven rehospitalizations.",
    # Unrelated readmission
    "Inpatient admission with NO condition occurrence within the PAD/vascular hierarchy. Uses the same concept set as vascular readmission applied as an exclusion (NOT EXISTS).",
    # NHD
    "Discharge to any destination other than home: SNF, inpatient rehabilitation, LTAC, or other non-home placement. Resolved dynamically via UB-04 codes '01'/'06' and OMOP concept 8536; identical logic to pad-oler-nhd-val.",
    # Return to work
    "Work disability as a proxy for failure to return to occupational activity. Leaf SNOMED concepts: temporarily and permanently unable to work. Severely undercounted; consider PROMIS Work or PORTRAIT as primary instrument."
  ),

  `OMOP Concept Mapping` = c(
    # Depression
    "condition_occurrence\nAncestor: 440383 (depressive disorder)",
    # Functional status
    "measurement\nAncestor: 4167605 (Barthel index)\nDescendants: 40481416 (modified); 44802294 (UK variant)",
    # Related readmission
    "visit_occurrence JOIN condition_occurrence\nAncestor: 317309 (PAD, 190 desc.)",
    # Unrelated readmission
    "visit_occurrence NOT EXISTS condition_occurrence\nExclusion ancestor: 317309",
    # NHD
    "visit_occurrence (discharged_to_concept_id)\nDynamic CTE: UB-04 '01','06'; OMOP 8536 'Home'; Maps-to targets\nNo fixed ancestor concept IDs",
    # Return to work
    "observation\nConcepts: 44792320 (temp. unable to work); 44792319 (perm. unable to work)\nLeaf concepts only; no descendants"
  ),

  `Validation Level` = c(
    "OHDSI PL #199\nLocal: depression (pending verification)",
    "Local: adl_katz_barthel",
    "Local: peripheral_arterial_disease",
    "Local: peripheral_arterial_disease",
    "Local: non_home_discharge",
    "Neither"
  ),

  `OMOP Completeness` = c(
    "Moderate\nPsychiatric diagnoses undercoded in surgical encounters; may need Clarity PHQ-9 flowsheets or drug_exposure proxy",
    "Low\nBarthel/Katz scores rarely mapped in EHR ETLs; requires Clarity nursing flowsheets or PT documentation",
    "High",
    "High",
    "Moderate\nDischarge disposition well-populated in claims; EHR ETL completeness varies",
    "Low\nEmployment status not routinely captured in clinical OMOP; requires PRO instrument"
  ),

  check.names = FALSE,
  stringsAsFactors = FALSE
)

names(table3_data) <- c(
  "Variable Name", "Variable Description",
  "OMOP Concept Mapping", "Validation Level", "OMOP Completeness"
)


# =============================================================================
# BUILD WORD DOCUMENT
# =============================================================================
build_outcome_report <- function(config) {

  output_dir <- config$output_folder
  if (!dir.exists(output_dir)) dir.create(output_dir, recursive = TRUE)

  # ---------------------------------------------------------------------------
  # archive_old_reports()
  #
  # Matches the archive logic used in R/report_prognostic.R .report_prognostic():
  # moves all existing .docx files in output_dir to output_dir/archive/ before
  # each run so only the latest report is visible at the top level.
  # Files that collide on the same date get an incrementing suffix (_2, _3 ...).
  # ---------------------------------------------------------------------------
  archive_old_reports <- function(dir) {
    existing <- list.files(dir, pattern = "\\.docx$",
                           full.names = TRUE, all.files = FALSE)
    if (length(existing) == 0L) return(invisible(NULL))

    archive_dir <- file.path(dir, "archive")
    dir.create(archive_dir, recursive = TRUE, showWarnings = FALSE)

    for (f in existing) {
      nm   <- basename(f)
      dest <- file.path(archive_dir, nm)

      # Avoid silently overwriting an existing archive entry on same-day re-runs.
      if (file.exists(dest)) {
        base <- tools::file_path_sans_ext(nm)
        ext  <- tools::file_ext(nm)
        i    <- 2L
        repeat {
          dest <- file.path(archive_dir, paste0(base, "_", i, ".", ext))
          if (!file.exists(dest)) break
          i <- i + 1L
        }
      }

      file.rename(f, dest)
    }

    invisible(NULL)
  }

  # Derive the report filename from the project directory name + datestamp,
  # matching the convention in .report_prognostic():
  #   {project_name}_outcome_tables_{YYYYMMDD}.docx
  project_name     <- basename(normalizePath(getwd(), winslash = "/", mustWork = FALSE))
  project_name     <- gsub("[^A-Za-z0-9_-]", "_", project_name)
  report_base_name <- paste(project_name, "outcome_tables", format(Sys.Date(), "%Y%m%d"), sep = "_")

  # Archive previous reports before writing, so only the latest is at top level.
  archive_old_reports(output_dir)

  out_path <- file.path(output_dir, paste0(report_base_name, ".docx"))

  # --- Page layout: US letter, 1-inch margins --------------------------------
  # officer::prop_section() is not pipe-compatible in older officer versions;
  # use body_set_default_section() applied after document creation.
  ps <- officer::prop_section(
    page_size    = officer::page_size(width = 8.5, height = 11),
    page_margins = officer::page_mar(
      top = 1, bottom = 1, left = 1, right = 1,
      header = 0.5, footer = 0.5
    ),
    type = "continuous"
  )
  doc <- officer::read_docx()
  doc <- officer::body_set_default_section(doc, ps)

  # ---------------------------------------------------------------------------
  # Title and introduction
  # ---------------------------------------------------------------------------
  doc <- officer::body_add_par(
    doc,
    "PAD Lower Extremity Revascularization: Patient-Centered Outcomes Framework",
    style = "heading 1"
  )
  doc <- officer::body_add_par(
    doc,
    paste0("Descriptive cohort study  |  Generated: ", format(Sys.Date(), "%B %d, %Y")),
    style = "heading 2"
  )

  # Introduction paragraph
  doc <- officer::body_add_par(
    doc,
    paste0(
      "This document defines the 19 patient-centered outcomes (PCOs) for the PAD ",
      "lower extremity revascularization descriptive study. Outcomes are grouped ",
      "into three domains reflecting the patient-centered priority framework ",
      "described by Suckow et al. (JVS), Shan et al. (ANZ J Surg), and the ",
      "PORTRAIT registry (Smolderen, Vasc Med 2023):"
    ),
    style = "Normal"
  )
  doc <- officer::body_add_par(doc, "•  Group A: Major medical outcomes (n=6)", style = "Normal")
  doc <- officer::body_add_par(doc, "•  Group B: Limb-related outcomes (n=7)",   style = "Normal")
  doc <- officer::body_add_par(doc, "•  Group C: Quality of life outcomes (n=6)", style = "Normal")

  doc <- officer::body_add_par(doc, "", style = "Normal")  # spacer

  # Validation source paragraph — split into lead sentence, two indented library
  # descriptions (List Paragraph style from reference template), and closing sentence.
  doc <- officer::body_add_par(
    doc,
    "Each outcome has been reviewed against two validation sources. ",
    style = "Normal"
  )
  # Indented paragraphs describing each validation source — matches the
  # "List Paragraph" style (0.5 in left indent) applied manually in Word.
  # officer 0.7.x: use body_add_fpar() + fpar() + fp_par() for custom indentation
  # since body_add_par() does not accept fp_p in this version.
  list_indent <- officer::fp_par(padding.left = 36,   # 36 pt ≈ 0.5 inch
                                  padding.right = 0,
                                  padding.top   = 2,
                                  padding.bottom = 2)
  list_text   <- officer::fp_text(font.size = 11, font.family = "Calibri")

  doc <- officer::body_add_fpar(
    doc,
    officer::fpar(
      officer::ftext(
        paste0(
          "The OHDSI Phenotype Library (ohdsi.github.io/PhenotypeLibrary) is a curated ",
          "repository of peer-reviewed, publicly validated phenotype algorithms submitted ",
          "by the OHDSI community. Phenotypes in this library have undergone formal review ",
          "and are considered the highest level of external validation available for OMOP studies. "
        ),
        prop = list_text
      ),
      fp_p = list_indent
    )
  )
  doc <- officer::body_add_fpar(
    doc,
    officer::fpar(
      officer::ftext(
        paste0(
          "The local phenotype library (phenotype_library/catalog.yaml in our lab development ",
          "workspace) contains concept sets developed for prior analyses conducted by our group. ",
          "These phenotypes have been reviewed by our team and have confirmed data in the Duke ",
          "OMOP instance, but formal phenotype validity has not been independently evaluated. "
        ),
        prop = list_text
      ),
      fp_p = list_indent
    )
  )
  doc <- officer::body_add_par(
    doc,
    paste0(
      "Where neither source provides coverage, the outcome is classified as Neither ",
      "and concept mappings represent a first-draft hypothesis requiring prospective validation."
    ),
    style = "Normal"
  )
  doc <- officer::body_add_par(doc, "", style = "Normal")  # spacer

  # Colour key as bullets
  doc <- officer::body_add_par(doc, "Validation Level colour coding:", style = "Normal")
  doc <- officer::body_add_par(doc, "•  Green: OHDSI Phenotype Library (PL ID shown)",    style = "Normal")
  doc <- officer::body_add_par(doc, "•  Blue: Local phenotype library (catalog ID shown)", style = "Normal")
  doc <- officer::body_add_par(doc, "•  Yellow: Neither — first-draft mapping only",  style = "Normal")

  doc <- officer::body_add_par(doc, "", style = "Normal")  # spacer
  doc <- officer::body_add_par(doc, "OMOP Completeness colour coding:", style = "Normal")
  doc <- officer::body_add_par(
    doc, "•  Green (High): Outcome well-captured in standard OMOP CDM tables",
    style = "Normal")
  doc <- officer::body_add_par(
    doc, "•  Yellow (Moderate): Partial capture expected; Clarity or chart review likely improves sensitivity",
    style = "Normal")
  doc <- officer::body_add_par(
    doc, "•  Red (Low): Outcome not reliably coded in standard CDM; Clarity, unstructured EHR, or patient-reported instrument required",
    style = "Normal")

  doc <- officer::body_add_break(doc)

  # ---------------------------------------------------------------------------
  # Table 1
  # ---------------------------------------------------------------------------
  doc <- officer::body_add_par(doc, "Table 1. Group A: Major Medical Outcomes", style = "heading 2")
  doc <- officer::body_add_par(
    doc,
    paste0(
      "Six major medical outcomes occurring after lower extremity revascularization. ",
      "MI, heart failure, and all-cause mortality have the highest data availability ",
      "from standard OMOP CDM. Cardiovascular mortality and stroke with residual ",
      "deficit have meaningful data gaps."
    ),
    style = "Normal"
  )
  doc <- flextable::body_add_flextable(doc, make_outcome_flextable(table1_data))
  doc <- officer::body_add_break(doc)

  # ---------------------------------------------------------------------------
  # Table 2
  # ---------------------------------------------------------------------------
  doc <- officer::body_add_par(doc, "Table 2. Group B: Limb-Related Outcomes", style = "heading 2")
  doc <- officer::body_add_par(
    doc,
    paste0(
      "Seven limb-related outcomes including amputation, wound, reintervention, ",
      "ambulatory function, and chronic pain. Amputation outcomes have the highest ",
      "phenotype confidence (local library, verified). Wound healing has no ",
      "standard OMOP representation and requires Clarity wound care flowsheet data."
    ),
    style = "Normal"
  )
  doc <- flextable::body_add_flextable(doc, make_outcome_flextable(table2_data))
  doc <- officer::body_add_break(doc)

  # ---------------------------------------------------------------------------
  # Table 3
  # ---------------------------------------------------------------------------
  doc <- officer::body_add_par(doc, "Table 3. Group C: Quality of Life Outcomes", style = "heading 2")
  doc <- officer::body_add_par(
    doc,
    paste0(
      "Six quality of life and social function outcomes. Non-home discharge and ",
      "readmission outcomes have the highest data availability. Functional status ",
      "decline and return to work have the highest data gaps and likely require ",
      "Clarity flowsheets or patient-reported instruments for adequate capture."
    ),
    style = "Normal"
  )
  doc <- flextable::body_add_flextable(doc, make_outcome_flextable(table3_data))

  doc <- officer::body_add_break(doc)

  # ---------------------------------------------------------------------------
  # Bibliography
  # ---------------------------------------------------------------------------
  doc <- officer::body_add_par(doc, "References", style = "heading 2")

  refs <- c(
    paste0(
      "1. Suckow BD, Goodney PP, Cambria RA, et al. Surgical revascularization of ",
      "infra-inguinal vessels: what factors predict success? J Vasc Surg. 2012. ",
      "doi:10.1016/j.jvs.2012.01.051"
    ),
    paste0(
      "2. Shan L, Saxena A, McMahon R, Newcomb A. A systematic review of ",
      "patient-reported outcome measures after lower extremity revascularization. ",
      "ANZ J Surg. 2013;83(6):404-411. doi:10.1111/ans.12121"
    ),
    paste0(
      "3. Smolderen KG, Gosch K, Mena-Hurtado C, et al. PORTRAIT: patient-centered ",
      "outcomes related to treatment practices in peripheral arterial disease — ",
      "rationale and design. Vasc Med. 2023. doi:10.1177/1358863X231152825"
    ),
    paste0(
      "4. Khan SZ, O'Brien-Irr MS, Rivero M, et al. Ambulatory status is an ",
      "important predictor of outcomes after lower extremity bypass. J Vasc Surg. ",
      "2017;65(4):1084-1091. doi:10.1016/j.jvs.2016.09.034"
    ),
    paste0(
      "5. Goodney PP, Holman K, Henke PK, et al. Regional intensity of vascular ",
      "care and lower extremity amputation rates. J Vasc Surg. 2013. ",
      "doi:10.1016/j.jvs.2012.11.068"
    ),
    paste0(
      "6. Mills JL Sr, Conte MS, Armstrong DG, et al. The Society for Vascular ",
      "Surgery Lower Extremity Threatened Limb Classification System (WIfI): ",
      "risk stratification based on wound, ischemia, and foot infection. ",
      "J Vasc Surg. 2014;59(1):220-234. doi:10.1016/j.jvs.2013.08.003"
    ),
    paste0(
      "7. Iannuzzi JC, Rickles AS, Kelly KN, et al. Defining high-quality surgical ",
      "care using outcome measures and a validated risk score: lessons from colorectal ",
      "surgery. J Am Coll Surg. 2014. [Referenced for ambulatory deficit covariate ",
      "concept set used in pad-oler-nhd-val and pad-amp-nhd-val.]"
    ),
    paste0(
      "8. OHDSI Phenotype Library. Available at: ",
      "https://ohdsi.github.io/PhenotypeLibrary. Accessed ", format(Sys.Date(), "%B %d, %Y"), "."
    ),
    paste0(
      "9. Observational Health Data Sciences and Informatics (OHDSI). ",
      "The Book of OHDSI. Available at: https://ohdsi.github.io/TheBookOfOhdsi. ",
      "Accessed ", format(Sys.Date(), "%B %d, %Y"), "."
    )
  )

  for (ref in refs) {
    doc <- officer::body_add_par(doc, ref, style = "Normal")
  }

  # --- Write ------------------------------------------------------------------
  print(doc, target = out_path)
  message("Report written to: ", normalizePath(out_path))
  invisible(out_path)
}
