#!/usr/bin/env bash
#
# LLM-as-judge over benchmark results. For each (scenario, config) cell with
# a non-empty .diff.txt, prompt a judge model to score:
#   - correctness (1-10): does the diff satisfy the scenario spec?
#   - quality     (1-10): idiomatic, clean, aligned with project conventions?
#
# Stores each verdict as <s>-<c>.judge.json next to the other sidecars.
# Idempotent: skips cells whose .judge.json already exists unless --force.
#
# Usage:
#   ./judge-results.sh sonnet-4-6            # judge every cell for this model
#   ./judge-results.sh sonnet-4-6 s7         # just one scenario
#   ./judge-results.sh sonnet-4-6 --force    # re-judge everything
#
# Model: Opus 4.7 by default (cross-model to avoid Sonnet-4.6 self-preference).
# Override with JUDGE_MODEL=claude-sonnet-4-6 ...

set -uo pipefail

MODEL_DIR="${1:?usage: judge-results.sh <model-dir> [scenario] [--force]}"
shift || true

SCENARIO_FILTER=""
FORCE=false
while [ $# -gt 0 ]; do
  case "$1" in
    --force) FORCE=true; shift ;;
    s[0-9]*) SCENARIO_FILTER="$1"; shift ;;
    *) echo "unknown arg: $1" >&2; exit 1 ;;
  esac
done

REPO_ROOT="$(git rev-parse --show-toplevel)"
RESULTS="$REPO_ROOT/benchmark/results/$MODEL_DIR"
SCENARIOS_DIR="$REPO_ROOT/benchmark/scenarios"

[ -d "$RESULTS" ] || { echo "no results at $RESULTS" >&2; exit 1; }

JUDGE_MODEL="${JUDGE_MODEL:-claude-opus-4-7}"
# Force subscription OAuth (API key path is rate-limited)
unset ANTHROPIC_API_KEY

judged=0
skipped=0
failed=0

for diff_file in "$RESULTS"/*.diff.txt; do
  [ -f "$diff_file" ] || continue

  base=$(basename "$diff_file" .diff.txt)
  scenario="${base%%-*}"
  config="${base#*-}"

  if [ -n "$SCENARIO_FILTER" ] && [ "$scenario" != "$SCENARIO_FILTER" ]; then
    continue
  fi

  judge_file="$RESULTS/${base}.judge.json"
  if [ -f "$judge_file" ] && ! $FORCE; then
    skipped=$((skipped + 1))
    continue
  fi

  # Pick the scenario prompt file
  scenario_prompt=$(ls "$SCENARIOS_DIR/${scenario}-"*.md 2>/dev/null | head -1)
  if [ -z "$scenario_prompt" ]; then
    echo "  [skip] $base — no scenario prompt found" >&2
    skipped=$((skipped + 1))
    continue
  fi

  # Check diff has real content (some cells have 0-byte diffs)
  diff_size=$(wc -c < "$diff_file" | tr -d ' ')
  if [ "$diff_size" -lt 200 ]; then
    echo "  [skip] $base — diff too small ($diff_size bytes)"
    echo '{"correctness": 0, "correctness_reason": "empty diff, nothing to judge", "quality": 0, "quality_reason": "empty diff, nothing to judge"}' > "$judge_file"
    skipped=$((skipped + 1))
    continue
  fi

  # Build the judge prompt
  prompt_file=$(mktemp)
  {
    cat <<'HEADER'
You are a senior Java/Spring backend engineer reviewing a code change produced by an AI coding agent. Grade it on correctness and quality. Be strict and concise.

SCENARIO BRIEF (what the agent was asked to do):
--- BEGIN SCENARIO ---
HEADER
    cat "$scenario_prompt"
    cat <<HEADER
--- END SCENARIO ---

AGENT'S DIFF (what the agent actually produced):
--- BEGIN DIFF ---
HEADER
    cat "$diff_file"
    cat <<'FOOTER'
--- END DIFF ---

Rate on two dimensions:

CORRECTNESS (1-10): Does the diff satisfy the scenario spec? Does it handle the stated edge cases? Does it compile (as far as you can tell from the diff)?
  - 10 = every requirement met, robust
  - 5  = works for happy path, notable gaps
  - 1  = broken or missing core requirements
  - 0  = no meaningful code change (empty/trivial diff)

QUALITY (1-10): Idiomatic Java, clean structure, matches project conventions, avoids dead code, appropriate test coverage?
  - 10 = PR-ready, reviewer wouldn't request changes
  - 5  = functional but rough — anti-patterns, noise, over/under-engineering
  - 1  = copy-paste, cluttered, or hacky
  - 0  = no meaningful code change to rate

Respond with ONLY this JSON (no prose, no markdown fence, no leading whitespace):
{"correctness": <int 0-10>, "correctness_reason": "<1-2 sentences>", "quality": <int 0-10>, "quality_reason": "<1-2 sentences>"}
FOOTER
  } > "$prompt_file"

  # Invoke the judge
  start_ts=$(date -u +%Y-%m-%dT%H:%M:%SZ)
  echo "[${start_ts}] judging ${scenario}/${config}..."

  raw_out=$(claude \
    --print \
    --output-format json \
    --dangerously-skip-permissions \
    --model "$JUDGE_MODEL" \
    "$(cat "$prompt_file")" 2>/dev/null) || { echo "  [fail] $base — claude call failed"; failed=$((failed + 1)); rm -f "$prompt_file"; continue; }

  # Extract the result text (which should be raw JSON)
  judge_text=$(echo "$raw_out" | jq -r '.result // ""')

  # Strip any stray markdown fences
  judge_text=$(echo "$judge_text" | sed 's/^```json$//; s/^```$//' | grep -v '^$' | head -20)

  # Validate it parses as JSON with the expected shape
  if echo "$judge_text" | jq -e '.correctness and .quality' >/dev/null 2>&1; then
    echo "$judge_text" | jq '.' > "$judge_file"
    judged=$((judged + 1))
    score_c=$(echo "$judge_text" | jq -r '.correctness')
    score_q=$(echo "$judge_text" | jq -r '.quality')
    echo "  [ok]   $base — correctness=$score_c quality=$score_q"
  else
    echo "  [fail] $base — judge reply didn't parse"
    echo "$raw_out" > "${judge_file}.raw"
    failed=$((failed + 1))
  fi

  rm -f "$prompt_file"
done

echo
echo "Judge pass complete: judged=$judged skipped=$skipped failed=$failed"
echo "Judge model: $JUDGE_MODEL"
