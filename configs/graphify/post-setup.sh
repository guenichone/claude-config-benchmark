#!/usr/bin/env bash
# Graphify config needs the pre-built knowledge graph (graphify-out/) present in
# the worktree so the PreToolUse hook and agent can reference it. Symlinked from
# the main repo to avoid duplicating the 3+ MB graph across 7 worktrees.
# Also installs context7-mcp if missing (same reason as other configs).
set -euo pipefail

MAIN_REPO="/Users/eguenichon/Development/project/share-class-hedging-app"
TARGET_LINK="$(pwd)/graphify-out"
SOURCE_DIR="$MAIN_REPO/graphify-out"

if [ -d "$SOURCE_DIR" ] && [ ! -e "$TARGET_LINK" ]; then
  ln -s "$SOURCE_DIR" "$TARGET_LINK"
  echo "  [graphify post-setup] symlinked graphify-out/ → $SOURCE_DIR"
elif [ ! -d "$SOURCE_DIR" ]; then
  echo "  [graphify post-setup] WARN: $SOURCE_DIR missing — graphify will have no graph" >&2
fi

if ! command -v context7-mcp >/dev/null 2>&1; then
  if command -v npm >/dev/null 2>&1; then
    npm install -g @upstash/context7-mcp >/dev/null 2>&1 \
      && echo "  [context7 post-setup] context7-mcp installed globally" \
      || echo "  [context7 post-setup] WARN: npm -g install failed"
  else
    echo "  [context7 post-setup] WARN: npm not found; context7 MCP will fail to launch" >&2
  fi
fi
