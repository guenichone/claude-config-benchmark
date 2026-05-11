#!/usr/bin/env bash
# Per-worktree serena setup:
#   1. Install serena-agent (via uv tool install) if not already present
#   2. Install context7-mcp globally (shared helper) if missing
#   3. Create + index the worktree's serena project so the MCP has a warm LSP
#      cache on first tool call. Without pre-indexing, serena's first call
#      stalls Claude Code's MCP probe (initialisation takes >10s; the probe
#      times out and the MCP is marked "Failed to connect").
#   4. The project.yml lives at <worktree>/.serena/ — each worktree has its own
#      state, so concurrent serena instances across worktrees don't collide.
#
# Run by setup-worktrees.sh with CWD = worktree root.
set -euo pipefail

WORKTREE="$(pwd)"

if command -v uv >/dev/null 2>&1; then
  uv tool install --from "git+https://github.com/oraios/serena" serena-agent >/dev/null 2>&1 \
    && echo "  [serena post-setup] serena-agent installed (uv tool)" \
    || echo "  [serena post-setup] WARN: uv tool install failed" >&2
else
  echo "  [serena post-setup] WARN: uv not found; serena MCP will fail to launch" >&2
  exit 0
fi

if ! command -v context7-mcp >/dev/null 2>&1; then
  if command -v npm >/dev/null 2>&1; then
    npm install -g @upstash/context7-mcp >/dev/null 2>&1 \
      && echo "  [context7 post-setup] context7-mcp installed globally" \
      || echo "  [context7 post-setup] WARN: npm -g install failed" >&2
  else
    echo "  [context7 post-setup] WARN: npm not found; context7 MCP will fail to launch" >&2
  fi
fi

# Pre-index this worktree so the MCP doesn't block on LSP initialisation at first call.
# `serena project index` auto-creates .serena/project.yml if missing and is idempotent.
if command -v serena >/dev/null 2>&1; then
  echo "  [serena post-setup] indexing worktree (can take 30-120s on first run)..."
  if serena project index --language java --log-level WARNING "$WORKTREE" >/tmp/serena-index.log 2>&1; then
    echo "  [serena post-setup] indexed $WORKTREE/.serena/"
  else
    echo "  [serena post-setup] WARN: serena project index failed — MCP may still work but probe may time out" >&2
    tail -5 /tmp/serena-index.log >&2 || true
  fi
fi
