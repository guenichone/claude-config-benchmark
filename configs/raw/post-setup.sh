#!/usr/bin/env bash
# Ensure context7-mcp is installed. npx -y at runtime times out under Claude Code's
# MCP probe because first-run package download exceeds the health-check window.
# Pre-installing via npm -g puts the binary in PATH for instant startup.
set -euo pipefail

if command -v context7-mcp >/dev/null 2>&1; then
  exit 0
fi

if ! command -v npm >/dev/null 2>&1; then
  echo "  [context7 post-setup] WARN: npm not found; context7 MCP will fail to launch" >&2
  exit 0
fi

npm install -g @upstash/context7-mcp >/dev/null 2>&1 || {
  echo "  [context7 post-setup] WARN: npm -g install failed; context7 MCP may fail to launch" >&2
  exit 0
}
echo "  [context7 post-setup] context7-mcp installed globally"
