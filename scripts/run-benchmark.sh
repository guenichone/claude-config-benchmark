#!/usr/bin/env bash
#
# Run one benchmark cell: (scenario, config). Generic — works against any
# git repository that has a benchmark/ directory with the expected layout
# (scenarios/<s>.md + scenarios/<s>.gate.sh, configs/<c>/settings.json).
#
# Usage:
#   BENCH_REPO=/path/to/target/repo \
#   BENCHMARK_MODEL=claude-sonnet-4-6 \
#     ./run-benchmark.sh s1 raw
#
# Defaults:
#   BENCH_REPO        = current working directory
#   BENCHMARK_MODEL   = claude-sonnet-4-6
#   BENCH_DIR         = $BENCH_REPO/benchmark
#   WORKTREE_ROOT     = $BENCH_REPO/.benchmarks
#   RESULTS_ROOT      = $BENCH_DIR/results/<model-without-claude-prefix>
#
# Each scenario <s>.md is the task prompt; <s>.gate.sh is a shell script run
# from the worktree root that exits 0 on success, non-zero on build/test fail.

set -uo pipefail

SCENARIO="${1:?usage: run-benchmark.sh <scenario> <config>}"
CONFIG="${2:?usage: run-benchmark.sh <scenario> <config>}"

BENCH_REPO="${BENCH_REPO:-$(pwd)}"
cd "$BENCH_REPO"

BENCHMARK_MODEL="${BENCHMARK_MODEL:-claude-sonnet-4-6}"
MODEL_DIR="${BENCHMARK_MODEL#claude-}"

# Force subscription OAuth for the child claude CLI (API keys can be rate-limited)
if [ "${BENCHMARK_USE_API_KEY:-0}" != "1" ]; then
  unset ANTHROPIC_API_KEY
fi

BENCH_DIR="${BENCH_DIR:-$BENCH_REPO/benchmark}"
WORKTREE_ROOT="${WORKTREE_ROOT:-$BENCH_REPO/.benchmarks}"
RESULTS="${RESULTS_ROOT:-$BENCH_DIR/results/$MODEL_DIR}"

WORKTREE="$WORKTREE_ROOT/${SCENARIO}-${CONFIG}"
CSV="$RESULTS/results.csv"

[ -d "$WORKTREE" ] || { echo "ERROR: worktree $WORKTREE missing — run setup-worktrees.sh first" >&2; exit 1; }

GATE="$BENCH_DIR/scenarios/${SCENARIO}.gate.sh"
if [ ! -x "$GATE" ]; then
  # Fallback: allow <s>-<slug>.gate.sh
  GATE=$(ls "$BENCH_DIR/scenarios/${SCENARIO}-"*.gate.sh 2>/dev/null | head -1)
fi
[ -x "$GATE" ] || { echo "ERROR: no gate script for $SCENARIO (expected $BENCH_DIR/scenarios/${SCENARIO}.gate.sh)" >&2; exit 1; }

mkdir -p "$RESULTS"
[ -f "$CSV" ] || echo "scenario,config,build,tests,num_turns,input_tokens,output_tokens,cache_read,cache_creation,total_tokens,cost_usd,permission_denials,mcp_servers,duration_s,session_id,timestamp" > "$CSV"

OUT_JSON="$RESULTS/${SCENARIO}-${CONFIG}.run.json"
LOG_FILE="$RESULTS/${SCENARIO}-${CONFIG}.log"
TIMESTAMP=$(date -u +%Y-%m-%dT%H:%M:%SZ)
TASK_FILE="$WORKTREE/.claude/task.md"

echo "━━━ Running ${SCENARIO} × ${CONFIG} (${BENCHMARK_MODEL}) ━━━"
echo "  repo:     $BENCH_REPO"
echo "  worktree: $WORKTREE"
echo "  prompt:   $TASK_FILE"
echo "  gate:     $GATE"
echo "  output:   $OUT_JSON"
echo

START_EPOCH=$(date +%s)

# Isolation flags (critical for honest comparison):
#   --setting-sources project : skip ~/.claude/settings.json so user-level agents
#     and plugin toggles don't leak in. Each config gets ONLY its .claude/settings.json.
#   --agents '{}'             : override any user-level subagent definitions that list
#     arbitrary MCPs in their tools: frontmatter (pure hallucination fuel otherwise).
#   --mcp-config .mcp.json --strict-mcp-config : load ONLY the worktree's MCP servers.
#     No global stubs polluting the tool registry.
# Note: even so, project-level MCP tools are only routed to subagents whose `tools:`
# frontmatter lists them — the parent session does NOT see them in headless mode.
MCP_FLAGS=()
if [ -f "$WORKTREE/.mcp.json" ]; then
  MCP_FLAGS=(--mcp-config "$WORKTREE/.mcp.json" --strict-mcp-config)
fi

# If the config ships custom subagents, let them load via --setting-sources project;
# otherwise override with --agents '{}' so user-level agents don't leak in.
AGENT_FLAGS=()
if [ -d "$WORKTREE/.claude/agents" ] && [ -n "$(ls "$WORKTREE/.claude/agents/" 2>/dev/null)" ]; then
  :
else
  AGENT_FLAGS=(--agents '{}')
fi

pushd "$WORKTREE" >/dev/null
claude \
  --print \
  --output-format json \
  --dangerously-skip-permissions \
  --setting-sources project \
  ${AGENT_FLAGS[@]+"${AGENT_FLAGS[@]}"} \
  ${MCP_FLAGS[@]+"${MCP_FLAGS[@]}"} \
  --model "$BENCHMARK_MODEL" \
  "$(cat "$TASK_FILE")" \
  > "$OUT_JSON" 2> "$LOG_FILE" || echo "WARN: claude exited non-zero, continuing to collect metrics"
popd >/dev/null

END_EPOCH=$(date +%s)
DURATION=$((END_EPOCH - START_EPOCH))

# Extract metrics. The run JSON's .usage is only the final turn — we want the
# session-summed totals from ~/.claude/projects/*/<session>.jsonl.
SESSION_ID=$(jq -r '.session_id // "unknown"' "$OUT_JSON" 2>/dev/null || echo "unknown")
NUM_TURNS=$(jq -r '.num_turns // 0' "$OUT_JSON" 2>/dev/null || echo 0)
COST_USD=$(jq -r '.total_cost_usd // 0' "$OUT_JSON" 2>/dev/null || echo 0)
PERM_DENIALS=$(jq -r '(.permission_denials // []) | length' "$OUT_JSON" 2>/dev/null || echo 0)

SESSION_JSONL=""
if [ "$SESSION_ID" != "unknown" ]; then
  SESSION_JSONL=$(find "$HOME/.claude/projects" -maxdepth 4 -name "${SESSION_ID}.jsonl" -type f 2>/dev/null | head -1)
fi

# Token accounting. Prefer run.json .modelUsage (aggregates parent + subagents);
# fall back to parent jsonl sum (undercounts subagents); last resort .usage (last turn).
MODEL_USAGE_KEYS=$(jq -r '(.modelUsage // {}) | keys | length' "$OUT_JSON" 2>/dev/null || echo 0)
if [ "${MODEL_USAGE_KEYS:-0}" != "0" ]; then
  INPUT_TOKENS=$(jq -r '[.modelUsage[].inputTokens // 0] | add' "$OUT_JSON" 2>/dev/null || echo 0)
  OUTPUT_TOKENS=$(jq -r '[.modelUsage[].outputTokens // 0] | add' "$OUT_JSON" 2>/dev/null || echo 0)
  CACHE_READ=$(jq -r '[.modelUsage[].cacheReadInputTokens // 0] | add' "$OUT_JSON" 2>/dev/null || echo 0)
  CACHE_CREATION=$(jq -r '[.modelUsage[].cacheCreationInputTokens // 0] | add' "$OUT_JSON" 2>/dev/null || echo 0)
elif [ -f "$SESSION_JSONL" ]; then
  INPUT_TOKENS=$(jq -s '[.[] | .message.usage.input_tokens // 0] | add' "$SESSION_JSONL" 2>/dev/null || echo 0)
  OUTPUT_TOKENS=$(jq -s '[.[] | .message.usage.output_tokens // 0] | add' "$SESSION_JSONL" 2>/dev/null || echo 0)
  CACHE_READ=$(jq -s '[.[] | .message.usage.cache_read_input_tokens // 0] | add' "$SESSION_JSONL" 2>/dev/null || echo 0)
  CACHE_CREATION=$(jq -s '[.[] | .message.usage.cache_creation_input_tokens // 0] | add' "$SESSION_JSONL" 2>/dev/null || echo 0)
else
  INPUT_TOKENS=$(jq -r '.usage.input_tokens // 0' "$OUT_JSON" 2>/dev/null || echo 0)
  OUTPUT_TOKENS=$(jq -r '.usage.output_tokens // 0' "$OUT_JSON" 2>/dev/null || echo 0)
  CACHE_READ=$(jq -r '.usage.cache_read_input_tokens // 0' "$OUT_JSON" 2>/dev/null || echo 0)
  CACHE_CREATION=$(jq -r '.usage.cache_creation_input_tokens // 0' "$OUT_JSON" 2>/dev/null || echo 0)
fi

TOTAL_TOKENS=$((INPUT_TOKENS + OUTPUT_TOKENS))

MCP_SERVERS=$(jq -r '(.enabledMcpjsonServers // []) | join("+") // "none"' "$WORKTREE/.claude/settings.json" 2>/dev/null)
MCP_SERVERS=${MCP_SERVERS:-none}

# Archive session jsonl
if [ -f "$SESSION_JSONL" ]; then
  cp "$SESSION_JSONL" "$RESULTS/${SCENARIO}-${CONFIG}.session.jsonl"
fi

# Archive diff, with --intent-to-add so new files have visible content
pushd "$WORKTREE" >/dev/null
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
} > "$RESULTS/${SCENARIO}-${CONFIG}.diff.txt" 2>&1 || true
popd >/dev/null

# Tool-call histogram sidecar
METRICS_JSON="$RESULTS/${SCENARIO}-${CONFIG}.metrics.json"
if [ -f "$SESSION_JSONL" ]; then
  jq -s --arg sid "$SESSION_ID" --arg scenario "$SCENARIO" --arg config "$CONFIG" --arg mcp "$MCP_SERVERS" '
    {
      scenario: $scenario, config: $config, session_id: $sid,
      mcp_servers: ($mcp | split("+")),
      tool_calls:
        [ .[] | (.message.content // []) | .[]? | select(.type == "tool_use") | .name ]
        | group_by(.) | map({(.[0]): length}) | add // {},
      tool_calls_total:
        [ .[] | (.message.content // []) | .[]? | select(.type == "tool_use") ] | length,
      turns:
        [ .[] | select(.type == "assistant") ] | length,
      tokens: {
        input:          [ .[] | .message.usage.input_tokens // 0 ]          | add,
        output:         [ .[] | .message.usage.output_tokens // 0 ]         | add,
        cache_read:     [ .[] | .message.usage.cache_read_input_tokens // 0 ]| add,
        cache_creation: [ .[] | .message.usage.cache_creation_input_tokens // 0 ] | add
      }
    }
  ' "$SESSION_JSONL" > "$METRICS_JSON" 2>/dev/null || true
fi

# Run the success gate in the worktree
pushd "$WORKTREE" >/dev/null
if "$GATE" >> "$LOG_FILE" 2>&1; then
  BUILD=OK; TESTS=OK
else
  # Let the gate script decide; if it fails we can't easily split build vs test
  BUILD=OK; TESTS=FAIL
fi
popd >/dev/null

echo "${SCENARIO},${CONFIG},${BUILD},${TESTS},${NUM_TURNS},${INPUT_TOKENS},${OUTPUT_TOKENS},${CACHE_READ},${CACHE_CREATION},${TOTAL_TOKENS},${COST_USD},${PERM_DENIALS},${MCP_SERVERS},${DURATION},${SESSION_ID},${TIMESTAMP}" >> "$CSV"

echo
printf "  build:    %s   tests: %s\n" "$BUILD" "$TESTS"
printf "  turns:    %s   denials: %s   mcps: %s\n" "$NUM_TURNS" "$PERM_DENIALS" "$MCP_SERVERS"
printf "  tokens:   in=%s out=%s cache_r=%s cache_w=%s total=%s  cost=\$%s\n" \
  "$INPUT_TOKENS" "$OUTPUT_TOKENS" "$CACHE_READ" "$CACHE_CREATION" "$TOTAL_TOKENS" "$COST_USD"
printf "  duration: %ss\n" "$DURATION"
echo "  appended → $CSV"

# MCP usage sanity check — scans parent + ALL subagent sessions for this worktree.
# When the parent delegates to a code-agent subagent, MCP calls happen in the
# subagent's own jsonl. Only checking the parent misses all the real work.
if [ "$MCP_SERVERS" != "none" ]; then
  PROJECT_DIR=$(find "$HOME/.claude/projects" -maxdepth 1 -type d -name "*${SCENARIO}-${CONFIG}" 2>/dev/null | head -1)
  if [ -n "$PROJECT_DIR" ] && [ -d "$PROJECT_DIR" ]; then
    echo "  mcp-check (parent + all subagents):"
    IFS='+' read -r -a _mcp_arr <<< "$MCP_SERVERS"
    # Recurse — subagent sessions live under <parent-session-id>/subagents/*.jsonl
    # bash 3 compatible
    _jsonls=$(find "$PROJECT_DIR" -name "*.jsonl" -type f 2>/dev/null)
    for mcp in "${_mcp_arr[@]}"; do
      [ -z "$mcp" ] && continue
      calls=0
      while IFS= read -r f; do
        [ -z "$f" ] && continue
        [ -f "$f" ] || continue
        c=$(jq -r 'select(.message.content) | .message.content[]? | select(.type=="tool_use") | .name' "$f" 2>/dev/null | grep -c "^mcp__${mcp}__")
        calls=$((calls + c))
      done <<< "$_jsonls"
      if [ "$calls" = "0" ]; then
        echo "    ⚠ $mcp: 0 calls (declared but never invoked — model chose not to, or MCP failed to expose tools)"
      else
        echo "    ✓ $mcp: $calls calls"
      fi
    done
  fi
fi
