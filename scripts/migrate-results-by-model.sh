#!/usr/bin/env bash
#
# One-shot migration: sort flat benchmark/results/*.{run.json,session.jsonl,metrics.json,diff.txt,log}
# into per-model subdirectories based on the model recorded in each session jsonl.
#
# Runs files through:
#   benchmark/results/<scenario>-<config>.*                (before)
# → benchmark/results/<model-dir>/<scenario>-<config>.*    (after)
#
# <model-dir> is derived from session jsonl's .message.model (e.g. claude-sonnet-4-6 → sonnet-4-6).
# Runs with mixed models in the jsonl are flagged as orphans and left in place.
# Existing results.csv/report.md are removed after migration — regenerate via collect-results.sh.

set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
RESULTS="$REPO_ROOT/benchmark/results"

cd "$RESULTS"

moved=0
orphans=0
skipped=0

for jsonl in *.session.jsonl; do
  [ -f "$jsonl" ] || continue

  base="${jsonl%.session.jsonl}"      # e.g. s1-code-graph
  models=$(jq -r '.message.model // empty' "$jsonl" 2>/dev/null | sort -u | grep -v '^<synthetic>$' | grep -v '^$')
  count=$(echo "$models" | wc -l | tr -d ' ')

  if [ -z "$models" ] || [ "$count" != "1" ]; then
    echo "  [orphan] $base — mixed/missing model: $(echo "$models" | tr '\n' ',' | sed 's/,$//')"
    orphans=$((orphans + 1))
    continue
  fi

  model_dir="${models#claude-}"       # claude-sonnet-4-6 → sonnet-4-6
  mkdir -p "$model_dir"

  for ext in run.json session.jsonl metrics.json diff.txt log; do
    src="${base}.${ext}"
    [ -f "$src" ] || continue
    mv "$src" "$model_dir/"
  done

  echo "  [ok] $base → $model_dir/"
  moved=$((moved + 1))
done

# Remove flat-level summary files (regenerated per-model)
for f in results.csv report.md resume.log phase2.log phase3.log graph-think.log; do
  [ -f "$f" ] && rm -f "$f" && echo "  [drop] $f (regenerate per-model via collect-results.sh)"
done

echo
echo "Migration complete: moved=$moved orphans=$orphans skipped=$skipped"
echo "Per-model directories now in $RESULTS/"
ls -d "$RESULTS"/*/ 2>/dev/null | sed 's|.*/||; s|/||' | sed 's/^/  - /'
