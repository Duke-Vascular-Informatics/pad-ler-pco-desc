################################################################################
# later_operation_sql.R
#
# PURPOSE
#   Make the "No later major operation before the diagnosis" rule run quickly. The
#   patients are the same; only the way SQL Server finds them changes.
#
# WHY (HADES workaround HW-018)
#   circe checks the rule in one statement that reads PROCEDURE_OCCURRENCE four or more
#   times. When few patients have the diagnosis, SQL Server can choose to repeat that work
#   row by row. At PRCC on 2026-12-30 lymphocele took 29 minutes and surgical site infection
#   32 seconds, with the same SQL apart from the diagnosis codes.
#
# WHAT IT DOES
#   The part of the rule that finds later operations does not depend on the diagnosis. This
#   function takes circe's own text for that part and runs it first, into temporary tables:
#     #rule_ops_<n>  the procedures in concept set <n>, one table per concept set
#     #later_ops     the operations that follow an index operation
#   The rule then reads #later_ops. No condition is added, removed or rewritten.
#
# HOW IT IS USED
#   Strategus builds each cohort's SQL from the JSON in the analysis specification when it
#   runs; it never reads inst/sql/sql_server/. It passes that SQL through the option below,
#   so set it BEFORE Strategus::execute():
#     options(strategus.cohortSqlOptimizationFunction = speed_up_later_operation_rule)
#   SQL without the rule comes back unchanged. If circe's text ever changes so that the rule
#   cannot be found safely, the SQL also comes back unchanged (slower, same patients), with a warning.
#
# KEEP IN SYNC: the original is phenotype_library/scripts/later_operation_sql.R in the
#   workspace. Studies hold exact copies in R/; tests/test_later_operation_rule.R compares them.
################################################################################

#' @param sql One cohort's SQL as CirceR::buildCohortQuery() returns it.
#' @return The same SQL with the later operations found once, first.
speed_up_later_operation_rule <- function(sql) {
  # The derived table that lists later operations: an operation with its own nested condition.
  open <- paste0("JOIN (\n  select PE.person_id, PE.event_id, PE.start_date, PE.end_date, PE.visit_occurrence_id, PE.sort_date FROM (\n",
                 "-- Begin Procedure Occurrence Criteria")
  text <- gsub("\r\n", "\n", sql, fixed = TRUE)
  at   <- gregexpr(open, text, fixed = TRUE)[[1]]
  if (at[1] == -1) return(sql)                                  # this cohort does not have the rule
  give_up <- function(why) { warning("Later operation rule left as circe wrote it (slower, same patients): ", why, call. = FALSE); sql }
  if (length(at) > 1) return(give_up("found more than once"))

  # Its closing bracket, by counting brackets from the opening one.
  start <- at + nchar("JOIN ")
  chars <- strsplit(substring(text, start), "")[[1]]
  depth <- cumsum((chars == "(") - (chars == ")"))
  end   <- start + which(depth == 0)[1] - 1
  if (is.na(end) || !startsWith(substring(text, end + 1), " A on A.person_id = P.person_id")) return(give_up("its end was not found"))
  block <- substr(text, start + 1, end - 1)

  # The statement that holds it starts at the last "select <n> as inclusion_rule_id" before it.
  heads <- gregexpr("select [0-9]+ as inclusion_rule_id, person_id, event_id\nINTO #Inclusion_", substr(text, 1, start))[[1]]
  if (heads[1] == -1) return(give_up("it is not in an inclusion rule"))
  head <- max(heads)

  # One temporary table per concept set of procedures, from circe's own select.
  select <- paste0("  select po\\.person_id,[^()]*DATEADD\\(day,1,po\\.procedure_date\\) as end_date \n  FROM @cdm_database_schema\\.PROCEDURE_OCCURRENCE po\n",
                   "JOIN #Codesets cs on \\(po\\.procedure_concept_id = cs\\.concept_id and cs\\.codeset_id = ([0-9]+)\\)")
  found  <- unique(regmatches(block, gregexpr(select, block))[[1]])
  if (length(found) < 2) return(give_up("its procedure queries were not found"))
  set    <- sub(paste0("(?s).*codeset_id = ([0-9]+)\\)$"), "\\1", found, perl = TRUE)
  if (anyDuplicated(set)) return(give_up("one concept set is read in two ways"))
  names  <- paste0("#rule_ops_", set)
  first  <- character(0)
  for (i in seq_along(found)) {
    block <- gsub(found[i], paste0("  select * from ", names[i]), block, fixed = TRUE)
    first <- c(first, paste0("SELECT * INTO ", names[i], " FROM (\n", found[i], "\n) ops;\n"))
  }
  temp  <- c(names, "#later_ops")
  first <- c("-- Later operations, found once (HADES workaround HW-018)\n", first,
             "SELECT DISTINCT person_id, event_id, start_date INTO #later_ops FROM (", block, ") later;\n\n")
  last  <- paste0("\n", paste0("TRUNCATE TABLE ", temp, ";\nDROP TABLE ", temp, ";\n", collapse = ""))

  tail  <- substring(text, end + 1)
  stop_ <- regexpr(";", tail, fixed = TRUE)                     # the end of the rule's own statement
  paste0(substr(text, 1, head - 1), paste(first, collapse = ""), substr(text, head, start - 1), "(SELECT person_id, event_id, start_date FROM #later_ops)",
         substr(tail, 1, stop_), last, substring(tail, stop_ + 1))
}
