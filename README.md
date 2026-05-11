# claude-config-benchmark

Empirically compare Claude Code tool configurations (MCPs + permissions) on realistic developer tasks in your codebase. Measures **tokens**, **cost**, **build/test pass-rate**, and **code quality** (via LLM-as-judge), so you can pick the right navigation stack for the task in front of you.

## What it does

For each (scenario, config) cell:

1. Spawns a `git worktree` with a scoped `.claude/settings.json` overlay restricting the agent to a specific tool set.
2. Invokes `claude --print` headless with a pinned model.
3. Runs a per-scenario success gate (e.g. `mvn verify -Dit.test=...`).
4. Records: token usage (session-summed), turns, cost, duration, tool-call histogram, the full `git diff` the agent produced, and the complete session jsonl.
5. Optionally: grades every diff with a **different** Claude model for correctness (1–10) and code quality (1–10).
6. Produces a markdown matrix you can hand to your team.

## Repo layout

```
claude-config-benchmark/
├── README.md            — this file
├── configs/             — .claude/settings.json overlays (one per nav strategy)
├── scenarios/           — your scenario prompts + success gates
├── templates/           — starting points when you add new scenarios
├── scripts/             — the harness
└── docs/                — empirical findings, config cheat-sheet
```

Against a target repo, the harness expects (or creates):

```
<target-repo>/
├── benchmark/
│   ├── configs/         — symlink or copy of configs/ from this framework
│   ├── scenarios/       — symlink or copy; must have <id>.md + <id>.gate.sh pairs
│   └── results/
│       ├── sonnet-4-6/
│       └── opus-4-7/    — one subdir per model you run
└── .benchmarks/         — git worktrees land here (gitignore this)
```

## The configs

| Config | MCPs / tools | Use-case (from empirical data) |
|---|---|---|
| **raw** | context7 only | Mechanical work (renames, small bug-fixes). Surprisingly strong on S7-rename. |
| **lsp** | `jdtls-lsp` plugin + context7 | Type-aware navigation for Java. Good on simple bug-fixes. |
| **code-graph** | `code-review-graph` MCP + context7 | Structural-graph navigation. 🥇 on S1-bugfix and S2-new-feature. |
| **serena** | `serena` MCP + context7 | Symbolic semantic nav. Best **quality** on refactors and renames; high token cost. |
| **lsp-graph** | lsp + code-graph + context7 | Tool-stacking. 🥇 quality on cross-stack (S6). |

All configs enable **context7** for doc lookup — it's a horizontal enhancement, not a separate axis.

> **Note on `sequential-thinking` MCP**: previously shipped as `seq-thinking`, `lsp-think`, `graph-think`, `serena-think` variants. Removed — empirically the MCP was invoked **0 times** across every `-think` run on Sonnet 4.6, because the model's built-in extended thinking covers the same ground. Apparent "gains" were run-to-run variance / sub-agent dispatch, not the MCP.

## Empirical recommendations (Sonnet 4.6)

| If the task is… | Pick | Why |
|---|---|---|
| Mechanical rename across many files | **raw** | 2.3k tokens, 9.5/10 quality on our rename benchmark. Nav overhead isn't paid back. |
| Small bug fix (1 method) | **code-graph** or **lsp** | Thinking overhead > benefit on localized edits. |
| Refactor with large existing context | **code-graph** | Graph-based navigation collapses the explore phase. |
| New feature spanning 4+ files | **lsp** or **code-graph** | Type-aware + structural nav beats raw grep. |
| Write end-to-end integration test | **lsp-graph** | Stacked navigation helps walk the call chain. |
| Cross-stack (backend + frontend) | **lsp-graph** | 🥇 quality on S6. |
| Quality-first, cost no object | **serena** | Top quality on refactors and renames. |

Full learnings: [`docs/FINDINGS.md`](docs/FINDINGS.md).

## Quick start

### 1. Prerequisites

```bash
jq --version       # macOS: brew install jq
claude --version   # need 2.x with --print + --output-format json + --model
```

The child `claude --print` session uses **subscription OAuth** (`~/.claude/.credentials.json`) by default. If you only have `ANTHROPIC_API_KEY` set, the runner unsets it inside the subshell. Set `BENCHMARK_USE_API_KEY=1` to override.

### 2. Wire the framework into a target repo

Option A — **symlink** (lets you iterate on framework + scenarios together):

```bash
cd /path/to/your/target/repo
mkdir -p benchmark
ln -s /path/to/claude-config-benchmark/configs  benchmark/configs
ln -s /path/to/claude-config-benchmark/scripts  benchmark/scripts
mkdir benchmark/scenarios benchmark/results
echo ".benchmarks/" >> .gitignore
echo "benchmark/results/" >> .gitignore
```

Option B — **copy** (frozen snapshot per project):

```bash
cp -r /path/to/claude-config-benchmark/* /path/to/your/target/repo/benchmark/
```

### 3. Write a scenario

Two files per scenario in `benchmark/scenarios/`:

- **`<id>.md`** — the prompt given to the agent. Use `templates/scenario-template.md` as a starting point.
- **`<id>.gate.sh`** — the success gate. Must exit 0 on pass. Use `templates/scenario-template.gate.sh`.

Scenario IDs are short: `s1`, `s2`, … Prefix-suffix like `s1-bug-fix.md` also works.

### 4. Run it

```bash
cd /path/to/your/target/repo
export BENCH_REPO=$PWD
export BENCHMARK_MODEL=claude-sonnet-4-6

# Create worktrees for all scenarios × all configs
./benchmark/scripts/setup-worktrees.sh

# Run one cell
./benchmark/scripts/run-benchmark.sh s1 code-graph

# Run the full matrix (takes hours — background it):
for s in s1 s2 s3; do
  for c in raw serena lsp code-graph lsp-graph; do
    ./benchmark/scripts/run-benchmark.sh "$s" "$c"
  done
done

# Regenerate diffs (needed if you ran older versions without --intent-to-add)
./benchmark/scripts/regen-diffs.sh sonnet-4-6

# Grade every cell (uses Opus 4.7 as judge by default; cross-model to avoid self-preference)
./benchmark/scripts/judge-results.sh sonnet-4-6

# Generate the report
./benchmark/scripts/collect-results.sh sonnet-4-6
cat benchmark/results/sonnet-4-6/report.md
```

### 5. Compare models

Run everything again with a different model; results land in a separate subdir:

```bash
BENCHMARK_MODEL=claude-opus-4-7 ./benchmark/scripts/run-benchmark.sh s1 code-graph
# → benchmark/results/opus-4-7/s1-code-graph.*

# Flip the judge so Opus runs get judged by Sonnet (cross-model fairness)
JUDGE_MODEL=claude-sonnet-4-6 ./benchmark/scripts/judge-results.sh opus-4-7
./benchmark/scripts/collect-results.sh opus-4-7
```

## Script reference

| Script | Purpose |
|---|---|
| `setup-worktrees.sh` | Create/reset git worktrees with `.claude/` overlays |
| `run-benchmark.sh` | Run ONE cell, collect metrics + diffs + session jsonl |
| `regen-diffs.sh` | Rebuild `.diff.txt` from worktrees with `git add --intent-to-add` (makes new files visible to the judge) |
| `judge-results.sh` | LLM-as-judge across every cell's diff; emits `<s>-<c>.judge.json` |
| `backfill-csv-from-sidecars.sh` | Recalculate CSV token columns from session-summed sidecars (run if you ran cells before `run-benchmark.sh` was fixed to sum sessions) |
| `collect-results.sh` | Generate `report.md` (matrix + judge + per-scenario tables) |
| `migrate-results-by-model.sh` | One-shot: sort a flat `results/` dir into per-model subdirs based on session jsonl |
| `cleanup-worktrees.sh` | Remove all `.benchmarks/*` worktrees and their branches |

## Gotchas we hit and fixed (so you don't have to)

1. **`claude --print` uses `ANTHROPIC_API_KEY` if set**. If that key hits a workspace cap you're stuck — the runner unsets it so children fall through to subscription OAuth.
2. **Maven (or any build tool) doesn't honour `http_proxy` env vars**. On corp networks, add a `<proxies>` block to `~/.m2/settings.xml`. The symptom is "`repo.maven.apache.org`: nodename nor servname provided, or not known."
3. **`git diff HEAD` shows `??` for untracked files, not content**. For greenfield scenarios this hides 90% of the agent's work from the judge. Our runner calls `git add --intent-to-add` on untracked files before capturing the diff.
4. **The run JSON's `.usage` is ONLY the last assistant turn**, not the session total. Our runner sums tokens from the session jsonl (at `~/.claude/projects/`) to get the real totals. Check `<cell>.metrics.json` for the canonical numbers.
5. **Model leakage**. If the global Claude Code session's active model changes between runs, the subprocess inherits it. Always pass `--model "$BENCHMARK_MODEL"` explicitly.
6. **Pin MCP versions and the judge model separately from the benchmarked model**. Cross-model judging avoids self-preference bias (~0.5-1.0 point lift in our internal tests).

## Cost awareness

A rough single-scenario estimate (Sonnet 4.6 × 5 configs):

- S1 bug-fix: ~$2 total (cheap)
- S2–S4 feature/audit: ~$9 total
- S5 Spring-IT: ~$12 (reads a lot)
- S6 cross-stack: ~$7
- S7 rename: ~$4

Full 5×7 matrix on Sonnet: ~$40–50. Same matrix on Opus: ~4-5× more.

## Contributing / adapting

- Adding a new **config** = drop a folder under `configs/` with `settings.json` (+ optional `mcp.json`). Naming convention: `<nav>` or `<combo>`.
- Adding a new **scenario** = pair of `<id>.md` + `<id>.gate.sh` in `scenarios/`. Keep gates idempotent and don't pre-populate caches that change run-to-run.
- Adding a new **model** = just `BENCHMARK_MODEL=claude-whatever ./run-benchmark.sh ...`. Results auto-route to `results/whatever/`.

## License

Copy whatever works for you.
