#!/usr/bin/env bash
#
# Create git worktrees + .claude/ overlays for benchmark runs.
#
# Usage:
#   ./setup-worktrees.sh                       # creates Phase 1 (all configs × S1)
#   ./setup-worktrees.sh s1 raw serena         # create a specific subset
#   ./setup-worktrees.sh --all                 # creates the full matrix (all scenarios × all configs)
#   ./setup-worktrees.sh --phase2 serena raw code-graph  # Phase 2: S2-S6 × given top-3 configs
#   ./setup-worktrees.sh --reset s4 serena     # wipe existing worktree + branch and recreate
#
# Worktrees are created at .benchmarks/<scenario>-<config>/ on branch bench-<scenario>-<config>.

set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

BENCH_DIR="$REPO_ROOT/benchmark"
WORKTREE_ROOT="$REPO_ROOT/.benchmarks"

ALL_SCENARIOS=(s1 s2 s3 s4 s5 s6 s7)
ALL_CONFIGS=(raw serena lsp lsp-graph code-graph)

RESET=false

# Phase 1: fast, must be serialised (git takes .git/worktrees.lock).
# Phase 2: slow (indexing), runs in parallel in the caller loop.
prepare_worktree_serial() {
  local scenario="$1"
  local config="$2"
  local branch="bench-${scenario}-${config}"
  local worktree="$WORKTREE_ROOT/${scenario}-${config}"

  if $RESET && [ -d "$worktree" ]; then
    echo "  [reset] ${scenario}/${config} → removing existing worktree + branch"
    git worktree remove --force "$worktree" >/dev/null 2>&1 || true
    git branch -D "$branch" >/dev/null 2>&1 || true
  fi

  if git worktree list --porcelain | grep -q "^worktree ${worktree}$"; then
    echo "  [skip] ${scenario}/${config} — worktree already exists"
    return 2
  fi

  echo "  [new]  ${scenario}/${config} → ${worktree}"
  git worktree add -b "$branch" "$worktree" HEAD >/dev/null

  mkdir -p "$worktree/.claude"
  cp "$BENCH_DIR/configs/$config/settings.json" "$worktree/.claude/settings.json"
  # Project-level MCP config lives at worktree root (.mcp.json), NOT .claude/mcp.json.
  # Claude Code silently ignores .claude/mcp.json — we learned this the hard way when
  # a whole matrix run showed 0 MCP tool calls across every configured server.
  if [ -f "$BENCH_DIR/configs/$config/mcp.json" ]; then
    sed "s|__WORKTREE_PATH__|$worktree|g" "$BENCH_DIR/configs/$config/mcp.json" > "$worktree/.mcp.json"
  fi
  # Project-level custom subagent definitions (see project repo for rationale).
  if [ -d "$BENCH_DIR/configs/$config/agents" ]; then
    mkdir -p "$worktree/.claude/agents"
    cp "$BENCH_DIR/configs/$config/agents/"*.md "$worktree/.claude/agents/" 2>/dev/null || true
  fi

  local scenario_file
  scenario_file=$(ls "$BENCH_DIR/scenarios/${scenario}-"*.md 2>/dev/null | head -1)
  if [ -z "$scenario_file" ]; then
    echo "    ERROR: no scenario file for ${scenario} in ${BENCH_DIR}/scenarios/" >&2
    return 1
  fi
  cp "$scenario_file" "$worktree/.claude/task.md"

  # Opt-in: pre-approve project MCP servers so headless `claude --print`
  # exposes their tools (trust dialog can't fire without a TTY).
  if [ "${BENCH_APPROVE_MCPS:-0}" = "1" ] && [ -f "$worktree/.mcp.json" ]; then
    local servers
    servers=$(jq -r '.mcpServers | keys[]' "$worktree/.mcp.json" 2>/dev/null)
    if [ -n "$servers" ]; then
      local cj="$HOME/.claude.json"
      local servers_json
      servers_json=$(printf '%s\n' $servers | jq -R . | jq -s .)
      jq --arg p "$worktree" --argjson s "$servers_json" '
        .projects[$p] = (.projects[$p] // {}) |
        .projects[$p].hasTrustDialogAccepted = true |
        .projects[$p].enabledMcpjsonServers = $s |
        .projects[$p].hasCompletedProjectOnboarding = true
      ' "$cj" > "${cj}.tmp" && mv "${cj}.tmp" "$cj"
      echo "    [mcp-approve] $(echo $servers | tr '\n' ',' | sed 's/,$//') for ${scenario}/${config}"
    fi
  fi
  return 0
}

# Post-setup can take minutes (serena indexing). Safe to parallelise across
# worktrees — each writes only inside its own directory.
run_post_setup_parallel() {
  local scenario="$1"
  local config="$2"
  local worktree="$WORKTREE_ROOT/${scenario}-${config}"
  local post_setup="$BENCH_DIR/configs/$config/post-setup.sh"
  if [ -x "$post_setup" ]; then
    (cd "$worktree" && "$post_setup")
  fi
}

mkdir -p "$WORKTREE_ROOT"

if [ "${1:-}" = "--reset" ]; then
  RESET=true
  shift
fi

if [ "${1:-}" = "--all" ]; then
  SCENARIOS=("${ALL_SCENARIOS[@]}")
  CONFIGS=("${ALL_CONFIGS[@]}")
elif [ "${1:-}" = "--phase2" ]; then
  shift
  SCENARIOS=(s2 s3 s4 s5 s6)
  CONFIGS=("$@")
  if [ ${#CONFIGS[@]} -eq 0 ]; then
    echo "ERROR: --phase2 requires config list, e.g. --phase2 serena raw code-graph" >&2
    exit 1
  fi
elif [ $# -ge 2 ]; then
  SCENARIOS=("$1"); shift
  CONFIGS=("$@")
  # allow single-scenario + "all" shortcut
  if [ "${CONFIGS[0]:-}" = "all" ]; then
    CONFIGS=("${ALL_CONFIGS[@]}")
  fi
else
  # default: Phase 1 — S1 × all configs
  SCENARIOS=(s1)
  CONFIGS=("${ALL_CONFIGS[@]}")
fi

echo "Creating worktrees for:"
echo "  scenarios: ${SCENARIOS[*]}"
echo "  configs:   ${CONFIGS[*]}"
echo

# Two-phase setup:
#   Phase 1 (serial): `git worktree add` must be serialised to avoid .git lock races.
#   Phase 2 (parallel): post-setup.sh (serena indexing, context7 install) runs concurrently.
# Set BENCH_SETUP_SERIAL=1 to force the entire pipeline sequential (for debugging).
SETUP_LOG_DIR="$WORKTREE_ROOT/.setup-logs"
mkdir -p "$SETUP_LOG_DIR"

to_post_setup=()
for scenario in "${SCENARIOS[@]}"; do
  for config in "${CONFIGS[@]}"; do
    if prepare_worktree_serial "$scenario" "$config"; then
      to_post_setup+=("$scenario:$config")
    fi
  done
done

if [ ${#to_post_setup[@]} -gt 0 ]; then
  echo
  if [ "${BENCH_SETUP_SERIAL:-0}" = "1" ]; then
    for cell in "${to_post_setup[@]}"; do
      run_post_setup_parallel "${cell%%:*}" "${cell##*:}"
    done
  else
    echo "  (${#to_post_setup[@]} post-setup hooks running in parallel)"
    pids=()
    cell_logs=()
    for cell in "${to_post_setup[@]}"; do
      scenario="${cell%%:*}"; config="${cell##*:}"
      cell_log="$SETUP_LOG_DIR/${scenario}-${config}.log"
      cell_logs+=("$cell_log")
      ( run_post_setup_parallel "$scenario" "$config" > "$cell_log" 2>&1 ) &
      pids+=($!)
    done
    wait "${pids[@]}"
    echo
    for cell_log in "${cell_logs[@]}"; do
      if [ -s "$cell_log" ]; then
        cat "$cell_log"
      fi
    done
  fi
fi

echo
echo "Done. Active worktrees:"
git worktree list | grep -E "\.benchmarks/" || echo "  (none)"
