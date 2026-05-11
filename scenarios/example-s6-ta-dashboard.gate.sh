#!/usr/bin/env bash
# Gate for the S6 example scenario (Spring Boot + Playwright IT).
# Adjust module/IT name for your own projects.
set -euo pipefail
mvn verify -pl share-class-hedging-backend -am \
  -Dit.test=TADashboardE2EIT \
  -DskipTests -Drevision=999-SNAPSHOT \
  -Dsurefire.failIfNoSpecifiedTests=false \
  -Dfailsafe.failIfNoSpecifiedTests=false \
  -DfailIfNoSpecifiedTests=false -DfailIfNoTests=false -q
