#!/usr/bin/env bash
#
# Regenerate benchmark/results/<model-dir>/*.diff.txt from the worktrees.
# Uses `git add -N` on untracked files first so new files show up as real diffs
# instead of `??` lines with no content. Critical for the LLM-as-judge to see
# the bulk of the agent's work on greenfield scenarios.
#
# Safe to re-run: worktrees are left with their intent-to-add markers (git
# status still shows the files; diff now includes their content).

set -uo pipefail

MODEL_DIR="${1:?usage: regen-diffs.sh <model-dir>}"
REPO_ROOT="$(git rev-parse --show-toplevel)"
RESULTS="$REPO_ROOT/benchmark/results/$MODEL_DIR"
WORKTREE_ROOT="$REPO_ROOT/.benchmarks"

[ -d "$RESULTS" ] || { echo "no results at $RESULTS" >&2; exit 1; }

regenerated=0
skipped=0

for diff_file in "$RESULTS"/*.diff.txt; do
  [ -f "$diff_file" ] || continue
  base=$(basename "$diff_file" .diff.txt)
  worktree="$WORKTREE_ROOT/${base}"

  if [ ! -d "$worktree" ]; then
    skipped=$((skipped + 1))
    continue
  fi

  pushd "$worktree" >/dev/null
  # intent-to-add all untracked files (doesn't stage content, just makes diff visible)
  git ls-files --others --exclude-standard 2>/dev/null | xargs -r -I{} git add --intent-to-add -- "{}" 2>/dev/null || true
  {
    echo "=== git status ==="
    git status --short
    echo
    echo "=== git diff --stat HEAD ==="
    git diff --stat HEAD
    echo
    echo "=== git diff HEAD ==="
    git diff HEAD
  } > "$diff_file" 2>&1
  popd >/dev/null

  regenerated=$((regenerated + 1))
done

echo "regen-diffs $MODEL_DIR: regenerated=$regenerated skipped=$skipped"
