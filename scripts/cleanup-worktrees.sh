#!/usr/bin/env bash
#
# Remove all benchmark worktrees and their branches.
#
# Usage:
#   ./cleanup-worktrees.sh            # interactive confirm
#   ./cleanup-worktrees.sh --yes      # no prompt

set -euo pipefail

REPO_ROOT="$(git rev-parse --show-toplevel)"
cd "$REPO_ROOT"

WORKTREES=$(git worktree list --porcelain | awk '/^worktree /{print $2}' | grep "/\.benchmarks/" || true)
BRANCHES=$(git branch --list 'bench-*' | sed 's/^[ *+]*//')

if [ -z "$WORKTREES" ] && [ -z "$BRANCHES" ]; then
  echo "Nothing to clean up."
  exit 0
fi

echo "Will remove:"
[ -n "$WORKTREES" ] && echo "$WORKTREES" | sed 's/^/  worktree: /'
[ -n "$BRANCHES" ]  && echo "$BRANCHES"  | sed 's/^/  branch:   /'

if [ "${1:-}" != "--yes" ]; then
  printf "\nProceed? [y/N] "
  read -r ans
  [ "$ans" = "y" ] || [ "$ans" = "Y" ] || { echo "aborted"; exit 1; }
fi

for wt in $WORKTREES; do
  git worktree remove --force "$wt" || true
done

for br in $BRANCHES; do
  git branch -D "$br" || true
done

git worktree prune
echo "Done."
