#!/usr/bin/env bash
#
# Generate benchmark/results/<model-dir>/report.md from results.csv + sidecars.
# Generic — reads scenario titles dynamically from scenarios/<s>*.md (first H1).
#
# Usage:
#   BENCH_REPO=/path/to/repo ./collect-results.sh sonnet-4-6
#
# Auto-reconstructs results.csv from sidecars if missing.

set -uo pipefail

BENCH_REPO="${BENCH_REPO:-$(git rev-parse --show-toplevel)}"

MODEL_DIR="${1:-sonnet-4-6}"

BENCH_DIR="${BENCH_DIR:-$BENCH_REPO/benchmark}"
RESULTS="$BENCH_DIR/results/$MODEL_DIR"
SCENARIOS_DIR="$BENCH_DIR/scenarios"
CSV="$RESULTS/results.csv"
REPORT="$RESULTS/report.md"

[ -d "$RESULTS" ] || { echo "No results directory at $RESULTS" >&2; exit 1; }

# Look up scenario title from the first H1 line of the scenario .md
title_for() {
  local s="$1"
  local f
  f=$(ls "$SCENARIOS_DIR/${s}."*.md "$SCENARIOS_DIR/${s}-"*.md "$SCENARIOS_DIR/${s}.md" 2>/dev/null | head -1)
  if [ -n "$f" ]; then
    grep -m1 '^# ' "$f" | sed 's/^# //'
  else
    echo "$s"
  fi
}

# Reconstruct results.csv from sidecars if missing
reconstruct_csv() {
  local out="$1"
  echo "scenario,config,build,tests,num_turns,input_tokens,output_tokens,cache_read,cache_creation,total_tokens,cost_usd,permission_denials,mcp_servers,duration_s,session_id,timestamp" > "$out"
  for metrics in "$RESULTS"/*.metrics.json; do
    [ -f "$metrics" ] || continue
    local base s c run log build tests
    base=$(basename "$metrics" .metrics.json)
    s="${base%%-*}"
    c="${base#*-}"
    run="$RESULTS/${base}.run.json"
    log="$RESULTS/${base}.log"

    build=OK; tests=OK
    if [ -f "$log" ]; then
      local tail_out last_line
      tail_out=$(tail -20 "$log" 2>/dev/null)
      last_line=$(echo "$tail_out" | grep -v '^$' | tail -1)
      if echo "$last_line" | grep -qE '^\[ERROR\]|\[ERROR\] Failed|FAILED|ERROR|Error:'; then
        if tail -40 "$log" | grep -qiE "compile error|compilation error|cannot find symbol"; then
          build=FAIL; tests=SKIP
        else
          build=OK; tests=FAIL
        fi
      fi
    fi

    local in_t out_t cache_r cache_w turns sid mcp cost denials
    in_t=$(jq -r '.tokens.input // 0' "$metrics")
    out_t=$(jq -r '.tokens.output // 0' "$metrics")
    cache_r=$(jq -r '.tokens.cache_read // 0' "$metrics")
    cache_w=$(jq -r '.tokens.cache_creation // 0' "$metrics")
    turns=$(jq -r '.turns // 0' "$metrics")
    sid=$(jq -r '.session_id // ""' "$metrics")
    mcp=$(jq -r '.mcp_servers | join("+") // "none"' "$metrics")
    [ -z "$mcp" ] && mcp=none

    cost=0; denials=0
    if [ -f "$run" ]; then
      cost=$(jq -s '.[-1].total_cost_usd // 0' "$run" 2>/dev/null || echo 0)
      denials=$(jq -s '(.[-1].permission_denials // []) | length' "$run" 2>/dev/null || echo 0)
    fi

    local total=$(( in_t + out_t ))
    echo "${s},${c},${build},${tests},${turns},${in_t},${out_t},${cache_r},${cache_w},${total},${cost},${denials},${mcp},0,${sid}," >> "$out"
  done
}

[ -f "$CSV" ] || { echo "reconstructing $CSV from sidecars..."; reconstruct_csv "$CSV"; }

verdict() {
  local b="$1" t="$2"
  if   [ "$b" = OK ] && [ "$t" = OK ];   then echo "PASS"
  elif [ "$b" = OK ] && [ "$t" = FAIL ]; then echo "FAIL tests"
  elif [ "$b" = OK ] && [ "$t" = SKIP ]; then echo "(n/a)"
  elif [ "$b" = FAIL ];                   then echo "FAIL build"
  else echo "—"
  fi
}

# ─── Build the report ─────────────────────────────────────────────────────
{
  echo "# Benchmark Results — $MODEL_DIR"
  echo
  echo "_Generated $(date -u +%Y-%m-%dT%H:%M:%SZ)_  ·  _Model: \`claude-$MODEL_DIR\`_"
  echo

  SCENARIOS_ALL=$(awk -F, 'NR>1 { print $1 }' "$CSV" | sort -u)
  CONFIGS_ALL=$(awk -F, 'NR>1 { print $2 }' "$CSV" | sort -u)

  echo "## Scenarios"
  echo
  echo "| ID | Title |"
  echo "|----|-------|"
  for s in $SCENARIOS_ALL; do
    printf "| **%s** | %s |\n" "$(echo $s | tr '[:lower:]' '[:upper:]')" "$(title_for $s)"
  done
  echo

  # === Token matrix ===
  echo "## Matrix — total tokens per (scenario, config)"
  echo
  echo "_🥇 lowest total within each scenario, 🥈 second, 🥉 third. ❌ = failed build/tests._"
  echo
  printf "| Config |"; for s in $SCENARIOS_ALL; do printf " %s |" "$(echo "$s" | tr '[:lower:]' '[:upper:]')"; done; echo
  printf '%s' "|--------|"; for s in $SCENARIOS_ALL; do printf '%s' "-----:|"; done; echo

  tmpdir=$(mktemp -d)
  for s in $SCENARIOS_ALL; do
    awk -F, -v s="$s" 'NR>1 && $1==s && $3=="OK" && $4=="OK" { print $10","$2 }' "$CSV" \
      | sort -n > "$tmpdir/$s"
  done

  for cfg in $CONFIGS_ALL; do
    printf "| **%s** |" "$cfg"
    for s in $SCENARIOS_ALL; do
      row=$(awk -F, -v s="$s" -v c="$cfg" 'NR>1 && $1==s && $2==c { print }' "$CSV" | tail -1)
      if [ -z "$row" ]; then
        printf " — |"; continue
      fi
      build=$(echo "$row" | awk -F, '{print $3}')
      tests=$(echo "$row" | awk -F, '{print $4}')
      total=$(echo "$row" | awk -F, '{print $10}')
      if [ "$build" != OK ] || [ "$tests" != OK ]; then
        printf " ❌ |"; continue
      fi
      rank=$(awk -F, -v c="$cfg" '$2==c { print NR; exit }' "$tmpdir/$s")
      case "$rank" in
        1) medal="🥇" ;; 2) medal="🥈" ;; 3) medal="🥉" ;; *) medal="" ;;
      esac
      pretty=$(awk -v n="$total" 'BEGIN {
        if (n+0 >= 1000) printf "%.1fk", n/1000; else printf "%d", n
      }')
      printf " %s %s |" "$medal" "$pretty"
    done
    echo
  done
  rm -rf "$tmpdir"
  echo

  # === Judge matrix (if any) ===
  any_judge=false
  for f in "$RESULTS/"*.judge.json; do [ -f "$f" ] && any_judge=true && break; done
  if $any_judge; then
    echo "## Matrix — judge score (correctness + quality averaged, 0-10)"
    echo
    echo "_🥇 highest combined score per scenario, 🥈 second, 🥉 third._"
    echo
    printf "| Config |"; for s in $SCENARIOS_ALL; do printf " %s |" "$(echo "$s" | tr '[:lower:]' '[:upper:]')"; done; echo
    printf '%s' "|--------|"; for s in $SCENARIOS_ALL; do printf '%s' ":---:|"; done; echo
    tmpdir2=$(mktemp -d)
    for s in $SCENARIOS_ALL; do
      : > "$tmpdir2/$s"
      for jf in "$RESULTS/${s}-"*.judge.json; do
        [ -f "$jf" ] || continue
        c=$(basename "$jf" .judge.json | sed "s/^${s}-//")
        correctness=$(jq -r '.correctness // 0' "$jf" 2>/dev/null)
        quality=$(jq -r '.quality // 0' "$jf" 2>/dev/null)
        combined=$(awk -v c="$correctness" -v q="$quality" 'BEGIN { printf "%.1f", (c + q) / 2 }')
        echo "${combined} ${c}" >> "$tmpdir2/$s"
      done
      sort -rn -k1 "$tmpdir2/$s" -o "$tmpdir2/$s"
    done
    for cfg in $CONFIGS_ALL; do
      printf "| **%s** |" "$cfg"
      for s in $SCENARIOS_ALL; do
        jf="$RESULTS/${s}-${cfg}.judge.json"
        if [ ! -f "$jf" ]; then printf " — |"; continue; fi
        correctness=$(jq -r '.correctness // 0' "$jf" 2>/dev/null)
        quality=$(jq -r '.quality // 0' "$jf" 2>/dev/null)
        combined=$(awk -v c="$correctness" -v q="$quality" 'BEGIN { printf "%.1f", (c + q) / 2 }')
        rank=$(awk -v c="$cfg" '$2==c { print NR; exit }' "$tmpdir2/$s")
        case "$rank" in
          1) medal="🥇" ;; 2) medal="🥈" ;; 3) medal="🥉" ;; *) medal="" ;;
        esac
        printf " %s %s |" "$medal" "$combined"
      done
      echo
    done
    rm -rf "$tmpdir2"
    echo
  fi

  # === Per-scenario details ===
  for s in $SCENARIOS_ALL; do
    echo "---"
    echo "## $(echo $s | tr '[:lower:]' '[:upper:]') — $(title_for $s)"
    echo
    echo "### Verdict"
    echo
    echo "| Config | Build | Tests | Outcome |"
    echo "|--------|:-----:|:-----:|---------|"
    awk -F, -v s="$s" 'NR>1 && $1==s {print}' "$CSV" | while IFS=, read -r _sc c build tests _rest; do
      v=$(verdict "$build" "$tests")
      printf "| %s | %s | %s | %s |\n" "$c" "$build" "$tests" "$v"
    done
    echo

    if $any_judge; then
      echo "### Code quality & correctness"
      echo
      echo "| Config | Correctness | Quality | Combined | Notes |"
      echo "|--------|:-----------:|:-------:|:--------:|-------|"
      rows=$(mktemp)
      for jf in "$RESULTS/${s}-"*.judge.json; do
        [ -f "$jf" ] || continue
        c=$(basename "$jf" .judge.json | sed "s/^${s}-//")
        correctness=$(jq -r '.correctness // 0' "$jf" 2>/dev/null)
        quality=$(jq -r '.quality // 0' "$jf" 2>/dev/null)
        qr=$(jq -r '.quality_reason // ""' "$jf" 2>/dev/null | tr '\n' ' ' | cut -c1-120)
        combined=$(awk -v c="$correctness" -v q="$quality" 'BEGIN { printf "%.1f", (c + q) / 2 }')
        echo "${combined}|${c}|${correctness}|${quality}|${qr}" >> "$rows"
      done
      sort -t'|' -k1 -rn "$rows" | awk -F'|' '{ printf "| %s | %s | %s | %s | %s |\n", $2, $3, $4, $1, $5 }'
      rm -f "$rows"
      echo
    fi
  done

  echo "---"
  echo
  echo "## Notes"
  echo
  echo "- Full per-cell artifacts: \`$RESULTS/<scenario>-<config>.{run.json,session.jsonl,metrics.json,diff.txt,log,judge.json}\`"
  echo "- Token totals are **session-summed** from the jsonl, not just the final turn."
} > "$REPORT"

echo "Wrote $REPORT"
