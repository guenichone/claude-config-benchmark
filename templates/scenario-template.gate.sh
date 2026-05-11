#!/usr/bin/env bash
#
# Success gate for scenario S<N>. Runs from the worktree root.
# Exit 0 = pass, non-zero = fail.
#
# Examples of things to put here (pick what your stack needs):
#   mvn verify -pl <module> -am -Dit.test=<NewITClassName> -DskipTests -q
#   npm run test -- --run <new.test.ts>
#   pytest tests/test_new_feature.py -q
#   cargo test <testname>
#
# Keep it a single command or short block. The harness pipes stdout+stderr
# into the per-cell .log file.

set -euo pipefail

# Replace with your success command:
exit 1
