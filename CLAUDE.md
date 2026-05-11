# claude-config-benchmark — CLAUDE.md

Framework for empirically comparing Claude Code tool configurations on real engineering tasks. Pick the right MCP/plugin/permission stack for the job, backed by measured token cost and LLM-judged code quality.

## What lives here

```
README.md                  — installation + usage (audience: users adopting the framework)
docs/
  FINDINGS.md              — empirical decision table (read this before recommending a config)
  CONFIG-CHEATSHEET.md     — surface area of each config
scripts/                   — bash scripts, the whole harness
configs/                   — .claude/settings.json overlays (the tool stacks we benchmark)
scenarios/                 — your benchmark prompts (<id>.md + <id>.gate.sh pairs)
templates/                 — starting points for new scenarios
```

**Audience for this file (CLAUDE.md)**: future Claude instances working on the framework itself — adding scripts, scenarios, configs, or debugging the harness. If you're using the framework on another codebase, read `README.md` instead.

## Core conventions

- **Every scenario is two files**: `<id>.md` (prompt for the benchmarked agent) + `<id>.gate.sh` (success criterion). They live side-by-side in `scenarios/`.
- **Scenario IDs are short** (`s1`, `s2`, …). Slug suffixes are fine (`s1-bug-fix.md`) — scripts strip them with `${name%%-*}`.
- **Every config is a directory** under `configs/` with `settings.json` (required) and optional `mcp.json`. Naming: `<nav>` or `<combo>`.
- **Tokens reported are session-summed** (from `~/.claude/projects/<id>.jsonl`), NEVER the run-JSON's `.usage` (that's last-turn-only — a well-hidden trap).
- **Diffs include new-file contents** via `git add --intent-to-add` in `run-benchmark.sh`. If you bypass the runner, the judge will score blind.

## Script responsibilities (don't overlap them)

| Script | Owns |
|---|---|
| `setup-worktrees.sh` | Creating `.benchmarks/<s>-<c>/` worktrees and seeding `.claude/{settings.json,mcp.json,task.md}` |
| `run-benchmark.sh` | ONE cell: headless `claude --print` → capture tokens/diff/session/log → append CSV row |
| `regen-diffs.sh` | Rebuild `.diff.txt` from worktrees (fixes old runs that captured `??` instead of new file content) |
| `backfill-csv-from-sidecars.sh` | Rewrite CSV token columns from session-summed `.metrics.json` (fixes old runs with last-turn-only totals) |
| `judge-results.sh` | LLM-as-judge across all cells with diffs → `.judge.json` sidecars |
| `collect-results.sh` | Generate `report.md` from CSV + sidecars + judge files |
| `migrate-results-by-model.sh` | One-shot: sort a flat `results/` dir into per-model subdirs |
| `cleanup-worktrees.sh` | Remove `.benchmarks/*` and `bench-*` branches |

If you add a new step, create a new script — don't stuff logic into an existing one.

## Adding a new scenario

1. Copy `templates/scenario-template.md` → `scenarios/s<N>.md` and write the task prompt.
2. Copy `templates/scenario-template.gate.sh` → `scenarios/s<N>.gate.sh` and set the success command.
3. Keep the gate: idempotent, exits 0 on pass, non-zero on fail, no network beyond whatever the build tool already needs.
4. The scenario is auto-discovered by `setup-worktrees.sh` — no script edits needed.

## Adding a new config

1. Create `configs/<name>/settings.json` with `enableAllProjectMcpServers: false`, an `enabledMcpjsonServers` list, a `permissions.allow` list scoped tightly.
2. If the config needs a local MCP server (e.g. code-review-graph), add `configs/<name>/mcp.json`.
3. Auto-discovered by `setup-worktrees.sh`.

## Non-negotiable behaviours

- **Never run `mvn`/`npm`/`pytest` from within the prompt** — the harness is the only place a build tool is allowed to run. Every scenario prompt ends with "Do NOT run mvn/npm yourself." This keeps the agent focused on writing code, not poking at infra.
- **Always pin `--model`** in `run-benchmark.sh`. Globally-active models leak into subprocesses otherwise — we lived that bug, the fix is in place, don't regress it.
- **Child sessions use subscription OAuth, not API key**. `run-benchmark.sh` unsets `ANTHROPIC_API_KEY`. Don't re-enable it unless `BENCHMARK_USE_API_KEY=1` — the alternative is workspace caps you can't see coming.
- **Don't hand-edit scores to make a config look better.** Honest output > marketing.
- **Don't add new scenarios as a reaction to one bad run**. Scenarios are stable contracts; agents are what we're measuring.

## Gotchas we hit and fixed

- `git diff HEAD` hides untracked files → use `git add --intent-to-add` before capturing. Fixed in `run-benchmark.sh` and backfilled by `regen-diffs.sh`.
- Run JSON `.usage` is final-turn-only → we sum the session jsonl for real totals.
- `http_proxy` env vars don't reach Maven's network layer → proxy must be in `~/.m2/settings.xml` `<proxies>`. Document this for users on corp networks.
- `claude --print` with `ANTHROPIC_API_KEY` inherits workspace caps, which can be already-exhausted → always prefer subscription OAuth.
- MCP indexing (serena, code-review-graph) has cold-start cost — for small-codebase benchmarks, thinking + nav can be *net slower* than raw.
- **Subscription OAuth tokens expire ~1 hour after last active Claude Code use.** A long batch (>1h) WILL hit 401s mid-run. Symptoms: cells complete in <1 s, `.run.json` shows `is_error: true, api_error_status: 401`, diffs are 72 bytes. Mitigations:
  - Batch runners should **fail fast on first 401** (don't plow through dozens of bad cells — check `.run.json` after each cell).
  - Keep a foreground Claude Code session active during batches if possible (token refreshes tied to interactive use).
  - Chunk batches into ≤1h runs, or wrap in a watchdog that refreshes OAuth between chunks.

## When recommending a config to a user

See `docs/FINDINGS.md` decision table. Rules of thumb:

- Mechanical rename → `raw`
- Small bug fix → `code-graph` or `lsp`
- Refactor with existing context → `code-graph` (or `serena` for quality)
- Greenfield feature → `code-graph`
- Test writing against existing flow → `lsp-graph`
- Cross-stack → `lsp-graph`
- Quality > cost → `serena`

Always give primary + fallback + anti-recommendation. Warn about known failure modes (serena cost, nav overhead on localized edits).

**`sequential-thinking` MCP was removed** after data showed it was invoked 0 times across every `-think` run on Sonnet 4.6. Don't reintroduce `-think` variants without first showing the tool is actually being called.

## Linked context

- The agent `~/.claude/agents/benchmark-config-advisor.md` uses this framework's data to advise users on config choice. Keep the agent's claims in sync with `docs/FINDINGS.md`.
- The original data came from running this harness against `~/Development/project/share-class-hedging-app/` on Sonnet 4.6 (and partially on Opus 4.7). If you want to re-verify claims, look at that project's `benchmark/results/sonnet-4-6/report.md`.
