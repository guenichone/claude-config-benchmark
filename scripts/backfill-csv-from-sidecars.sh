#!/usr/bin/env bash
#
# One-shot: rewrite the token columns (input, output, cache_read, cache_creation, total)
# of an existing benchmark/results/<model-dir>/results.csv using the session-summed
# values from the per-run <s>-<c>.metrics.json sidecar.
#
# Fixes CSV rows that were written by the old run-benchmark.sh (last-turn-only totals).
# Rows that don't have a matching sidecar are left untouched.
#
# Usage:
#   ./backfill-csv-from-sidecars.sh sonnet-4-6
#   ./backfill-csv-from-sidecars.sh opus-4-7

set -uo pipefail

MODEL_DIR="${1:?usage: backfill-csv-from-sidecars.sh <model-dir>}"
REPO_ROOT="$(git rev-parse --show-toplevel)"
RESULTS="$REPO_ROOT/benchmark/results/$MODEL_DIR"
CSV="$RESULTS/results.csv"

[ -f "$CSV" ] || { echo "no CSV at $CSV" >&2; exit 1; }

TMP=$(mktemp)
# Header
head -1 "$CSV" > "$TMP"

patched=0
kept=0
total=0

tail -n +2 "$CSV" | while IFS= read -r line; do
  total=$((total + 1))
  scenario=$(echo "$line" | cut -d, -f1)
  config=$(echo "$line"   | cut -d, -f2)
  build=$(echo "$line"    | cut -d, -f3)
  tests=$(echo "$line"    | cut -d, -f4)
  turns=$(echo "$line"    | cut -d, -f5)
  cost=$(echo "$line"     | cut -d, -f11)
  denials=$(echo "$line"  | cut -d, -f12)
  mcp=$(echo "$line"      | cut -d, -f13)
  dur=$(echo "$line"      | cut -d, -f14)
  sid=$(echo "$line"      | cut -d, -f15)
  ts=$(echo "$line"       | cut -d, -f16)

  sidecar="$RESULTS/${scenario}-${config}.metrics.json"
  if [ -f "$sidecar" ]; then
    in_t=$(jq -r '.tokens.input // 0' "$sidecar" 2>/dev/null)
    out_t=$(jq -r '.tokens.output // 0' "$sidecar" 2>/dev/null)
    cache_r=$(jq -r '.tokens.cache_read // 0' "$sidecar" 2>/dev/null)
    cache_w=$(jq -r '.tokens.cache_creation // 0' "$sidecar" 2>/dev/null)
    new_turns=$(jq -r '.turns // 0' "$sidecar" 2>/dev/null)
    total_t=$(( in_t + out_t ))
    # Preserve original NUM_TURNS if sidecar has 0 (shouldn't happen, but defensive)
    [ "$new_turns" != "0" ] && turns="$new_turns"
    echo "${scenario},${config},${build},${tests},${turns},${in_t},${out_t},${cache_r},${cache_w},${total_t},${cost},${denials},${mcp},${dur},${sid},${ts}" >> "$TMP"
    patched=$((patched + 1))
  else
    echo "$line" >> "$TMP"
    kept=$((kept + 1))
  fi
done

# Overwrite CSV atomically
mv "$TMP" "$CSV"
echo "backfill $MODEL_DIR: patched=$(grep -c "^s" "$CSV" | head -1) total rows (sidecar data used where available)"
