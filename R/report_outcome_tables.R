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
#   4. Validation Level     — OHDSI PL / Local Phenotype Library / Neither
#   5. Data Availability    — likelihood that required data are not immediately
#                             available in standard OMOP CDM (may require
#                             Clarity or unstructured EHR access)
#
# OUTPUT
# ------
#   <config$output_folder>/outcome_tables.docx
#
# CALLED BY
# ---------
#   workflow/08_run_analysis_and_manuscript_report.R (run_word_report block)
#   or sourced directly for standalone report generation.
# =============================================================================

# -----------------------------------------------------------------------------
# Helper — build a flextable from a data frame with standard outcome table
# formatting: bold header, alternating row shading, word-wrap in all cells,
# fixed column widths proportional to content, and a caption.
# -----------------------------------------------------------------------------
make_outcome_flextable <- function(df, caption) {

  # Column widths in inches (must sum to ≤ 6.5 for US letter portrait margins)
  col_widths <- c(
    "Variable Name"        = 1.1,
    "Variable Description" = 1.8,
    "OMOP Concept Mapping" = 1.7,
    "Validation Level"     = 1.0,
    "Data Availability"    = 0.9
  )

  ft <- flextable::flextable(df) |>
    # ----- Caption (above table) ------------------------------------------
    flextable::set_caption(caption) |>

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
      i   = df[["Validation Level"]] == "OHDSI Phenotype Library",
      j   = "Validation Level",
      bg  = "#C6EFCE",
      part = "body") |>
    flextable::bg(
      i   = df[["Validation Level"]] == "Local Phenotype Library",
      j   = "Validation Level",
      bg  = "#BDD7EE",
      part = "body") |>
    flextable::bg(
      i   = df[["Validation Level"]] == "OHDSI PL + Local Library",
      j   = "Validation Level",
      bg  = "#C6EFCE",
      part = "body") |>
    flextable::bg(
      i   = df[["Validation Level"]] == "Neither",
      j   = "Validation Level",
      bg  = "#FFEB9C",
      part = "body") |>

    # ----- Data Availability colour coding ---------------------------------
    # Low = green; Moderate = yellow; High = orange/red
    flextable::bg(
      i   = grepl("^Low", df[["Data Availability"]]),
      j   = "Data Availability",
      bg  = "#C6EFCE",
      part = "body") |>
    flextable::bg(
      i   = grepl("^Moderate", df[["Data Availability"]]),
      j   = "Data Availability",
      bg  = "#FFEB9C",
      part = "body") |>
    flextable::bg(
      i   = grepl("^High", df[["Data Availability"]]),
      j   = "Data Availability",
      bg  = "#FFC7CE",
      part = "body") |>

    # ----- Word wrap and borders -------------------------------------------
    flextable::set_table_properties(width = 1, layout = "autofit") |>
    flextable::border_outer(
      border = officer::fp_border(color = "#2F5496", width = 1.5)) |>
    flextable::border_inner_h(
      border = officer::fp_border(color = "#BFBFBF", width = 0.5)) |>
    flextable::border_inner_v(
      border = officer::fp_border(color = "#BFBFBF", width = 0.5))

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
    paste0(
      "Death from any cause during the study period. Cohort entry = death date ",
      "per the OMOP death table. No clinical cause required. Primary reference ",
      "outcome for all-cause survival analyses."
    ),
    # CV mortality
    paste0(
      "Death attributed to a cardiovascular cause, operationalised as a death ",
      "record whose cause_concept_id maps to the ischemic heart disease concept ",
      "hierarchy. Captures MI, coronary artery disease, and related cardiac death. ",
      "Caveat: cause_concept_id is frequently NULL or inconsistently coded."
    ),
    # MI
    paste0(
      "New acute myocardial infarction (STEMI or NSTEMI) recorded as a condition ",
      "occurrence. First qualifying event per person in the study window. Includes ",
      "all MI subtypes via ancestor rollup of SNOMED 4329847."
    ),
    # Stroke
    paste0(
      "Stroke with documented residual neurological deficit, operationalised via ",
      "late-effects-of-cerebrovascular-disease conditions (SNOMED ancestor 434056). ",
      "Captures hemiplegia, aphasia, dysphagia, ataxia, apraxia, vertigo, and ",
      "paralytic syndromes following stroke — not acute CVA without sequelae."
    ),
    # HF
    paste0(
      "Acute decompensated heart failure recorded as a condition occurrence. ",
      "Includes all heart failure subtypes (systolic, diastolic, HFpEF, HFrEF, ",
      "acute/chronic) via ancestor rollup of SNOMED 316139. First event per person."
    ),
    # VTE
    paste0(
      "Venous thromboembolism comprising deep vein thrombosis (lower limb) and ",
      "pulmonary embolism. Two SNOMED ancestors: 440417 (PE, all subtypes) and ",
      "43531681 (acute DVT lower limb). No single broad DVT ancestor exists in ",
      "this vocabulary build."
    )
  ),

  `OMOP Concept Mapping` = c(
    # All-cause mortality
    "Table: death\nConcept IDs: none required\n(standard OMOP death table; no cause filter)",
    # CV mortality
    "Table: death\nAncestor: 4185932 'Ischemic heart disease' (SNOMED)\nFilter: cause_concept_id via concept_ancestor",
    # MI
    "Table: condition_occurrence\nAncestor: 4329847 'Myocardial infarction' (SNOMED)\nOHDSI PL: 71 (AMI with inpatient)\nCatalog: myocardial_infarction [pending]",
    # Stroke
    "Table: condition_occurrence\nAncestor: 434056 'Late effects of cerebrovascular disease' (SNOMED)\nKey descendants: hemiplegia, aphasia, paralytic syndrome after stroke\nOHDSI PL: 70/75 (acute stroke — not sequelae-specific)",
    # HF
    "Table: condition_occurrence\nAncestor: 316139 'Heart failure' (SNOMED)\nOHDSI PL: 68 (HF with inpatient)\nCatalog: heart_failure [verified]",
    # VTE
    "Table: condition_occurrence\nAncestors: 440417 'Pulmonary embolism' (SNOMED); 43531681 'Acute DVT lower limb' (SNOMED)\nOHDSI PL: 247 (DVT)"
  ),

  `Validation Level` = c(
    "OHDSI PL + Local Library",   # all-cause mortality (PL 25)
    "Local Phenotype Library",     # CV mortality (catalog: ischemic_heart_disease pending)
    "OHDSI PL + Local Library",   # MI (PL 71, catalog pending)
    "OHDSI Phenotype Library",    # stroke (PL 70/75; catalog pending)
    "OHDSI PL + Local Library",   # HF (PL 68, catalog verified)
    "OHDSI Phenotype Library"     # VTE/DVT (PL 247)
  ),

  `Data Availability` = c(
    # All-cause mortality
    paste0("Low — death table populated in most US claims and institutional EHR ",
           "ETLs. In-hospital death well-captured; out-of-hospital death may ",
           "require SSA death file linkage for completeness."),
    # CV mortality
    paste0("High — cause_concept_id is NULL or missing in the majority of ",
           "claims-based and most EHR-based OMOP instances. Likely requires ",
           "Clarity death summary documentation, death certificate data, or ",
           "vital statistics linkage to assign cardiovascular cause of death."),
    # MI
    paste0("Low — acute MI is reliably captured as a condition occurrence in both ",
           "claims (ICD-10-CM I21.x) and EHR problem lists. Sensitivity may be ",
           "lower for NSTEMI without troponin biomarker context."),
    # Stroke
    paste0("Moderate — acute stroke is well-captured; stroke sequelae (I69.x) are ",
           "inconsistently coded in US administrative data. Residual deficit coding ",
           "may require Clarity rehabilitation therapy notes, discharge summary ",
           "review, or structured neurological assessment flowsheets."),
    # HF
    paste0("Low — heart failure is reliably captured as a condition occurrence in ",
           "claims and EHR. Decompensation vs. stable HF distinction may require ",
           "clinical context (e.g., BNP, diuretic dosing), but overall availability ",
           "from standard OMOP is high."),
    # VTE
    paste0("Low — DVT and PE are reliably captured in claims (ICD-10-CM I26.x, ",
           "I82.x) and EHR condition occurrence. Radiology report confirmation ",
           "(Clarity) may improve specificity but is not required for basic capture.")
  ),

  check.names = FALSE,
  stringsAsFactors = FALSE
)

# Fix column names for display
names(table1_data) <- c(
  "Variable Name", "Variable Description",
  "OMOP Concept Mapping", "Validation Level", "Data Availability"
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
    "Loss of Independent Ambulation",
    "Chronic Pain"
  ),

  `Variable Description` = c(
    # Major amputation
    paste0(
      "Lower extremity amputation proximal to the ankle: above-knee (AKA/transfemoral), ",
      "below-knee (BKA/transtibial), through-knee (knee disarticulation), hip ",
      "disarticulation, supramalleolar/ankle disarticulation, and hemipelvectomy. ",
      "Excludes Syme and Pirogoff at-ankle procedures (classified as minor)."
    ),
    # Minor amputation
    paste0(
      "Lower extremity amputation at or distal to the ankle: toe, ray, transmetatarsal ",
      "(TMA), forefoot, midfoot, hindfoot, Chopart, Lisfranc, transtarsal, and Syme/",
      "Pirogoff at-malleolar procedures (heel-preserving). Excludes all proximal ",
      "amputations captured in major amputation."
    ),
    # Wound complication
    paste0(
      "Post-operative wound infection, dehiscence, or prosthetic graft infection following ",
      "lower extremity revascularization. Captures SSI subtypes (superficial incisional, ",
      "deep incisional, organ-space) via SNOMED 4334801 ancestor rollup. Excludes obstetric ",
      "and corneal transplant infections."
    ),
    # Wound healing
    paste0(
      "Wound closure or skin grafting procedure as a proxy for wound healing. ",
      "Operationalised via procedure occurrence for skin graft (SNOMED 2006555). ",
      "This is a positive-event proxy — wound resolution itself is not directly ",
      "coded in standard OMOP CDM. Low specificity: includes skin grafts for all ",
      "indications (burns, trauma, non-vascular)."
    ),
    # Reintervention
    paste0(
      "Repeat lower extremity revascularization procedure following index LER. ",
      "Captures open arterial bypass (SNOMED 4236706, 'Arterial bypass of lower ",
      "limb artery') and superficial femoral artery angioplasty (SNOMED 4049546). ",
      "Popliteal/tibial endovascular concepts require additional curation."
    ),
    # Ambulatory status
    paste0(
      "Documented ambulatory deficit or mobility impairment in the observation table. ",
      "Four SNOMED Observation-domain concepts applied with OR logic: walking aid use ",
      "(4012645), abnormal gait (437643), walking disability (439405), difficulty ",
      "walking (36714126). Adapted from the Iannuzzi 2020 ambu_deficit covariate ",
      "used in pad-oler-nhd-val and pad-amp-nhd-val."
    ),
    # Chronic pain
    paste0(
      "Chronic pain condition including post-amputation pain, ischemic rest pain, ",
      "neuropathic pain, and other persistent pain syndromes. Ancestor rollup of ",
      "SNOMED 436096 'Chronic pain' — includes 'Chronic pain following amputation' ",
      "(37155938) as a confirmed descendant."
    )
  ),

  `OMOP Concept Mapping` = c(
    # Major amputation
    paste0("Table: procedure_occurrence\n",
           "Ancestors: 4195136 AKA; 4338257 BKA; 4143795 through-knee;\n",
           "4242396 hip disarticulation; 4264289 ankle disarticulation;\n",
           "36675618 hemipelvectomy (all SNOMED)\n",
           "Catalog: major_amputation [verified 2026-05-13]"),
    # Minor amputation
    paste0("Table: procedure_occurrence\n",
           "Ancestors: 4108565 'Amputation of the foot' (55 desc);\n",
           "4169822 Syme; 2006242 ICD9 84.14; 2105451 CPT 27888\n",
           "Catalog: minor_amputation [verified 2026-05-13]"),
    # Wound complication
    paste0("Table: condition_occurrence\n",
           "Ancestor: 4334801 'Surgical site infection' (SNOMED)\n",
           "Exclusions: obstetric wound (4062133); corneal transplant (725618–725621)\n",
           "Catalog: surgical_site_infection [verified 2026-04-02]"),
    # Wound healing
    paste0("Table: procedure_occurrence\n",
           "Ancestor: 2006555 'Free skin graft' (SNOMED/CPT)\n",
           "NOTE: low-specificity proxy; no verified phenotype available.\n",
           "Validation: Neither"),
    # Reintervention
    paste0("Table: procedure_occurrence\n",
           "Ancestors: 4236706 'Arterial bypass of lower limb artery' (SNOMED);\n",
           "4049546 'Angioplasty of SFA' (SNOMED)\n",
           "Catalog: oler_procedure / eler_procedure [verified]\n",
           "NOTE: tibial/popliteal angioplasty concepts need additional curation"),
    # Ambulatory status
    paste0("Table: observation\n",
           "Ancestors: 4012645 walking aid use; 437643 abnormal gait;\n",
           "439405 walking disability; 36714126 difficulty walking (all SNOMED)\n",
           "Catalog: ambulatory_deficit [verified 2026-05-12]"),
    # Chronic pain
    paste0("Table: condition_occurrence\n",
           "Ancestor: 436096 'Chronic pain' (SNOMED)\n",
           "Key descendant: 37155938 'Chronic pain following amputation'\n",
           "Validation: Neither")
  ),

  `Validation Level` = c(
    "Local Phenotype Library",   # major amputation
    "Local Phenotype Library",   # minor amputation
    "Local Phenotype Library",   # SSI
    "Neither",                   # wound healing
    "Local Phenotype Library",   # reintervention
    "Local Phenotype Library",   # ambulatory deficit
    "Neither"                    # chronic pain
  ),

  `Data Availability` = c(
    # Major amputation
    paste0("Low — amputation procedures are reliably coded via CPT and ICD-10-PCS ",
           "in both claims and EHR. Among the highest-confidence outcomes in ",
           "administrative OMOP data."),
    # Minor amputation
    paste0("Low — toe, ray, and TMA procedures are reliably captured in procedure ",
           "occurrence. Standard claims coding is consistent for all minor ",
           "amputation levels."),
    # Wound complication
    paste0("Moderate-High — SSI is systematically undercoded in administrative data; ",
           "sensitivity estimated at 30–50% from claims alone. Likely requires ",
           "Clarity wound culture results, nursing wound assessment flowsheets, ",
           "or infection control surveillance records for adequate capture."),
    # Wound healing
    paste0("High — positive wound healing events are not routinely coded as ",
           "discrete entries in OMOP CDM. Skin graft procedures are a low-",
           "specificity proxy. Accurate wound resolution documentation requires ",
           "Clarity wound clinic notes, wound measurement flowsheets, or ",
           "structured wound care documentation (e.g., Voalte, Epic Wound)."),
    # Reintervention
    paste0("Low-Moderate — bypass and major endovascular procedures are reliably ",
           "coded in claims. EHR procedure occurrence may be incomplete for ",
           "catheter-based interventions. Tibial/peroneal angioplasty concept ",
           "coverage needs additional curation before use."),
    # Ambulatory status
    paste0("Moderate-High — observation table coverage for ambulatory status ",
           "concepts is highly source-dependent. Nursing assessments and PT notes ",
           "are often in unstructured text. Likely requires Clarity nursing ",
           "flowsheets (ADL assessments, mobility assessments) or physical therapy ",
           "documentation to improve sensitivity."),
    # Chronic pain
    paste0("Moderate-High — chronic pain is systematically undercoded in surgical ",
           "administrative data; episodic billing captures acute pain better than ",
           "chronic conditions. Likely requires Clarity pain management notes, ",
           "problem list review, or analgesic prescription patterns (drug_exposure) ",
           "as a corroborating proxy.")
  ),

  check.names = FALSE,
  stringsAsFactors = FALSE
)

names(table2_data) <- c(
  "Variable Name", "Variable Description",
  "OMOP Concept Mapping", "Validation Level", "Data Availability"
)


# =============================================================================
# TABLE 3 — Group C: Quality of Life Outcomes
# =============================================================================
table3_data <- data.frame(
  `Variable Name` = c(
    "Depression / Psychiatric Diagnosis",
    "Functional Status Decline",
    "Vascular-Related Readmission",
    "Non-Vascular Readmission",
    "Non-Home Discharge",
    "Return to Work / Prior Activity"
  ),

  `Variable Description` = c(
    # Depression
    paste0(
      "New depressive or anxiety disorder diagnosis recorded as a condition ",
      "occurrence after the index revascularization. Ancestor rollup of SNOMED ",
      "440383 'Depressive disorder' captures MDD, dysthymia, persistent depressive ",
      "disorder, and subtypes. OHDSI PL 199 covers MDD specifically; the ancestor ",
      "approach is broader."
    ),
    # Functional status
    paste0(
      "Decline in a standardized functional assessment score (Barthel Index or ",
      "Katz ADL) recorded in the OMOP measurement table. Ancestor: SNOMED 4167605 ",
      "'Barthel index' (covers standard, modified, and UK variants). Actual score ",
      "comparison vs. baseline is performed in Step 8 analysis, not at cohort ",
      "entry. Availability depends on ETL extraction of assessment scores."
    ),
    # Related readmission
    paste0(
      "Inpatient admission (visit_concept_id = 9201) with at least one condition ",
      "occurrence during the visit within the broadly vascular/PAD concept hierarchy ",
      "(SNOMED 317309 'Peripheral arterial occlusive disease', 190 descendants). ",
      "Captures readmissions driven by underlying vascular disease or its complications."
    ),
    # Unrelated readmission
    paste0(
      "Inpatient admission with NO condition occurrence during the visit within the ",
      "vascular/PAD hierarchy. Captures comorbidity-driven hospitalizations unrelated ",
      "to the index revascularization. Uses the same concept set as vascular-related ",
      "readmission (317309) as an exclusion filter via NOT EXISTS."
    ),
    # NHD
    paste0(
      "Discharge from inpatient admission to any destination other than home. Operationalised ",
      "via a dynamic UB-04 CTE resolving home discharge codes '01' (routine home) and '06' ",
      "(home health service), plus OMOP concept 8536 'Home' and all Maps-to targets. ",
      "Non-home = known, non-null discharged_to_concept_id not in the home set. ",
      "Identical logic to pad-oler-nhd-val primary outcome."
    ),
    # Return to work
    paste0(
      "Work disability or inability to work as a proxy for failure to return to ",
      "occupational activity. Observation concepts: 44792320 'Temporarily unable to work' ",
      "and 44792319 'Permanently unable to work'. Both are leaf concepts with no ",
      "descendants. Employment status is not routinely captured in clinical OMOP CDM; ",
      "this outcome is expected to be severely undercounted."
    )
  ),

  `OMOP Concept Mapping` = c(
    # Depression
    paste0("Table: condition_occurrence\n",
           "Ancestor: 440383 'Depressive disorder' (SNOMED)\n",
           "OHDSI PL: 199 (Major Depressive Disorder — narrower)\n",
           "Catalog: depression [status: pending — concept not yet live-verified]"),
    # Functional status
    paste0("Table: measurement\n",
           "Ancestor: 4167605 'Barthel index' (SNOMED, Staging/Scales)\n",
           "Descendants: Modified Barthel (40481416); UK Barthel (44802294)\n",
           "LOINC panel 1617262 / score 1617389 can supplement\n",
           "Catalog: adl_katz_barthel [status: ?]"),
    # Related readmission
    paste0("Tables: visit_occurrence JOIN condition_occurrence\n",
           "Ancestor: 317309 'Peripheral arterial occlusive disease' (SNOMED)\n",
           "190 descendants (PAD, CLTI, rest pain, acute occlusion)\n",
           "Catalog: peripheral_arterial_disease [verified 2026-05-14]"),
    # Unrelated readmission
    paste0("Tables: visit_occurrence NOT EXISTS condition_occurrence\n",
           "Exclusion ancestor: 317309 'Peripheral arterial occlusive disease'\n",
           "Same concept set as vascular-related readmission (applied as exclusion)\n",
           "Catalog: peripheral_arterial_disease [verified 2026-05-14]"),
    # NHD
    paste0("Table: visit_occurrence (discharged_to_concept_id)\n",
           "Dynamic CTE: UB-04 codes '01', '06'; OMOP 8536 'Home';\n",
           "Maps-to targets of UB-04 anchors\n",
           "No fixed ancestor concept IDs — visit-based outcome\n",
           "Catalog: non_home_discharge [verified]"),
    # Return to work
    paste0("Table: observation\n",
           "Concepts: 44792320 'Temporarily unable to work';\n",
           "44792319 'Permanently unable to work' (both SNOMED, leaf concepts)\n",
           "NOTE: no descendants; no OHDSI PL entry; severely undercounted\n",
           "Validation: Neither\n",
           "Consider PROMIS Work subscale or PORTRAIT survey as primary measure")
  ),

  `Validation Level` = c(
    "OHDSI PL + Local Library",   # depression (PL 199, catalog pending)
    "Local Phenotype Library",     # functional status (catalog adl_katz_barthel ?)
    "Local Phenotype Library",     # related readmission (catalog PAD verified)
    "Local Phenotype Library",     # unrelated readmission (same)
    "Local Phenotype Library",     # NHD (catalog verified)
    "Neither"                      # return to work
  ),

  `Data Availability` = c(
    # Depression
    paste0("Moderate — psychiatric diagnoses are undercoded in surgical administrative ",
           "data; depression diagnoses are frequently absent from the active problem ",
           "list in vascular surgery visits. May require Clarity mental health ",
           "encounter notes, PHQ-9 scores from Epic flowsheets, or new antidepressant ",
           "prescriptions (drug_exposure) as a corroborating proxy."),
    # Functional status
    paste0("High — structured Barthel/Katz assessment scores appear in the OMOP ",
           "measurement table only when explicitly documented and mapped by the ETL. ",
           "Coverage is absent in most claims-based data and variable in EHR sources. ",
           "Likely requires Clarity nursing flowsheets (ADL assessment sections), ",
           "Epic SmartForms, or physical therapy documentation for systematic capture."),
    # Related readmission
    paste0("Low — inpatient visit occurrence and associated diagnosis codes are ",
           "reliably captured in both claims and EHR OMOP instances. Vascular ",
           "diagnosis coding is generally consistent for inpatient stays."),
    # Unrelated readmission
    paste0("Low — same visit_occurrence infrastructure as vascular-related ",
           "readmission. Condition coding completeness for non-vascular diagnoses ",
           "is equivalent to standard inpatient documentation."),
    # NHD
    paste0("Low-Moderate — discharged_to_concept_id field completeness depends on ",
           "ETL implementation. Well-populated in claims-based ETLs using UB-04 ",
           "fields. EHR-based ETLs vary; may require Clarity ADT discharge ",
           "disposition field mapping to confirm completeness."),
    # Return to work
    paste0("High — employment status and occupational activity are not routinely ",
           "captured in clinical OMOP CDM (claims or EHR). Observation concepts ",
           "for work disability are rarely coded. Likely requires Clarity social ",
           "work documentation, disability assessment forms, or a dedicated patient-",
           "reported outcome instrument (PROMIS Work subscale; PORTRAIT survey). ",
           "Consider this outcome exploratory pending data quality review.")
  ),

  check.names = FALSE,
  stringsAsFactors = FALSE
)

names(table3_data) <- c(
  "Variable Name", "Variable Description",
  "OMOP Concept Mapping", "Validation Level", "Data Availability"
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
  # Files that collide on the same date get an incrementing suffix (_2, _3 …).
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
  #   {project_name}_report_{YYYYMMDD}.docx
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

  # --- Title page block -------------------------------------------------------
  doc <- doc |>
    officer::body_add_par(
      "PAD Lower Extremity Revascularization: Patient-Centered Outcomes Framework",
      style = "heading 1"
    ) |>
    officer::body_add_par(
      paste0(
        "Study: pad-ler-pco-desc  •  Descriptive cohort study\n",
        "Outcome tables generated: ", format(Sys.Date(), "%B %d, %Y")
      ),
      style = "Normal"
    ) |>
    officer::body_add_par("", style = "Normal") |>   # spacer

    officer::body_add_par(
      paste0(
        "Outcomes are grouped into three domains: Group A (Major Medical), ",
        "Group B (Limb-Related), and Group C (Quality of Life), reflecting the ",
        "patient-centered priority framework described by Suckow et al. (JVS), ",
        "Shan et al. (ANZ J Surg), and Smolderen/PORTRAIT (Vasc Med 2023).\n\n",
        "Validation Level colour coding: ",
        "■ Green = OHDSI Phenotype Library match; ",
        "■ Blue = local phenotype library (catalog.yaml); ",
        "■ Yellow = neither source covers this outcome.\n\n",
        "Data Availability colour coding: ",
        "■ Green = Low likelihood of data gap in standard OMOP CDM; ",
        "■ Yellow = Moderate — some Clarity or chart review likely needed; ",
        "■ Red = High — routine OMOP CDM capture unlikely; ",
        "Clarity, unstructured EHR, or patient-reported instrument required."
      ),
      style = "Normal"
    ) |>
    officer::body_add_break()

  # --- Table 1 ---------------------------------------------------------------
  doc <- doc |>
    officer::body_add_par(
      "Table 1. Group A: Major Medical Outcomes",
      style = "heading 2"
    ) |>
    officer::body_add_par(
      paste0(
        "Six major medical outcomes occurring after lower extremity revascularization. ",
        "These are standard perioperative and cardiovascular outcomes well-represented ",
        "in the OHDSI Phenotype Library. MI, heart failure, and all-cause mortality ",
        "have the highest data availability from standard OMOP CDM. Cardiovascular ",
        "mortality and stroke with residual deficit have meaningful data gaps."
      ),
      style = "Normal"
    ) |>
    flextable::body_add_flextable(
      make_outcome_flextable(
        table1_data,
        "Table 1. Group A: Major Medical Outcomes after Lower Extremity Revascularization"
      )
    ) |>
    officer::body_add_break()

  # --- Table 2 ---------------------------------------------------------------
  doc <- doc |>
    officer::body_add_par(
      "Table 2. Group B: Limb-Related Outcomes",
      style = "heading 2"
    ) |>
    officer::body_add_par(
      paste0(
        "Seven limb-related outcomes including amputation, wound, reintervention, ",
        "ambulatory function, and chronic pain. Amputation outcomes have the highest ",
        "confidence phenotypes (local library, verified). Wound healing and chronic ",
        "pain have no validated phenotypes and high data-availability risk — both ",
        "are likely to require Clarity or unstructured EHR data."
      ),
      style = "Normal"
    ) |>
    flextable::body_add_flextable(
      make_outcome_flextable(
        table2_data,
        "Table 2. Group B: Limb-Related Outcomes after Lower Extremity Revascularization"
      )
    ) |>
    officer::body_add_break()

  # --- Table 3 ---------------------------------------------------------------
  doc <- doc |>
    officer::body_add_par(
      "Table 3. Group C: Quality of Life Outcomes",
      style = "heading 2"
    ) |>
    officer::body_add_par(
      paste0(
        "Six quality of life and social function outcomes. Non-home discharge and ",
        "readmission (vascular and non-vascular) have the highest data availability ",
        "from standard OMOP. Functional status decline and return to work have the ",
        "highest data gaps — both likely require Clarity flowsheets or patient-",
        "reported instruments for adequate capture."
      ),
      style = "Normal"
    ) |>
    flextable::body_add_flextable(
      make_outcome_flextable(
        table3_data,
        "Table 3. Group C: Quality of Life Outcomes after Lower Extremity Revascularization"
      )
    )

  # --- Write ------------------------------------------------------------------
  print(doc, target = out_path)
  message("Report written to: ", normalizePath(out_path))
  invisible(out_path)
}
