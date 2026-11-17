# drivers/

JDBC driver bundle for the dev-container runner (`StrategusCodeToRun.R` reads `drivers/jdbc-runtime/`).
Only the downloaded zip is tracked; `sqljdbc_13.2/` and `jdbc-runtime/` are gitignored and must be staged
locally (extract the zip and copy the jre11 jar into `jdbc-runtime/`). The legacy `R/drivers.R` auto-provisioning
was retired with the old scaffold. On PRCC the driver comes from `duke-prcc-deploy/common/drivers/`.
