# Empirical findings — Claude Code config benchmark

Based on a configs × 7 scenarios matrix executed against a Spring Boot 3.5 + Java 25 codebase (~200 Java files across 4 Maven modules) on Claude Sonnet 4.6. LLM-as-judge was Claude Opus 4.7.

## Scenarios used

| ID | Kind | What the task tests |
|---|---|---|
| S1 | Bug fix (1 method) | Localized edit |
| S2 | New feature (endpoint) | Greenfield 4-6 files |
| S3 | Refactor (extract service from 252-LOC class, rewrite 898-LOC test) | Change existing code heavily |
| S4 | Audit trail via JPA EntityListener | Additive — entity + listener + migration + IT |
| S5 | End-to-end Spring IT for PostNav flow | Writing new test against existing code (read-heavy) |
| S6 | Live TA dashboard (REST + static HTML + Playwright IT) | Cross-stack greenfield |
| S7 | Cross-module rename (~17 types, ~33 files) | Mechanical, wide-scope refactor |

## Top-level takeaways

1. **`sequential-thinking` MCP is dead weight on current Sonnet.**
   - In every `-think` run (s1–s7 × `seq-thinking` / `lsp-think` / `graph-think` / `serena-think`), the `mcp__sequential-thinking__sequentialthinking` tool was invoked **0 times**.
   - Sonnet 4.6 already does the planning via built-in extended thinking; it never reaches for the external tool.
   - Apparent wins of `-think` variants in the original matrix were run-to-run variance (n=1 per cell) and sub-agent dispatch, not the MCP.
   - Configs removed: `seq-thinking`, `lsp-think`, `graph-think`, `serena-think`.

2. **Serena wins quality, not cost.**
   - 🥇 on judge quality on refactors and renames.
   - Top-3 on tokens in only 2 scenarios.
   - Symbolic navigation produces more idiomatic code, at a price.

3. **Raw (no nav MCP) is shockingly competitive on mechanical work.**
   - S7 rename: `raw` 🥇 on BOTH tokens (2.3k) AND quality (9.5/10).
   - When the task is "change every X to Y", nav tools get in the way.

4. **Tool-stacking is useful for quality, not cost.**
   - `lsp-graph` (lsp + code-graph) didn't clearly beat `lsp` alone or `code-graph` alone on tokens.
   - But: 🥇 quality on S6 cross-stack.
   - Suggests: dual nav helps *get the right abstractions* without dramatically reducing exploration depth.

5. **`code-graph` is the default recommendation for most Java tasks.**
   - 🥇 on S1 bug-fix (16.4k tokens) and S2 new-feature.
   - Strong on refactors once sequential-thinking illusion is stripped out.

## Decision table

| Task shape | First choice | Why | Fallback |
|---|---|---|---|
| Rename / mechanical cross-module | **raw** | Nav overhead unrewarded | lsp |
| Small bug fix | **code-graph** | Cheapest in S1 (16.4k) | lsp |
| Refactor with lots of existing context | **code-graph** | Best among surviving configs | serena (for quality) |
| New feature, 4-6 files | **code-graph** | Best S2 ratio | lsp |
| End-to-end test writing | **lsp-graph** | Walks call chain efficiently | code-graph |
| Greenfield cross-stack | **lsp-graph** | 🥇 quality on S6 | lsp |
| Quality > cost | **serena** | Top quality on refactors/renames | lsp-graph |

## Model pinning matters

Early runs of this benchmark leaked the globally-active Claude Code model (sometimes Sonnet 4.6, sometimes Opus 4.7) into config cells at random. Some configs were effectively benchmarked on two different models. The corrected matrix (pinned `--model` in the harness) showed the gap between configs *within a model* is the real signal; gaps across models are a separate axis.

**Opus 4.7 vs Sonnet 4.6** (partial data): Opus takes ~30-50% more tokens per cell on average but judge scores are typically 0.5-1.0 points higher on complex scenarios. Cost scales ~4-5×. Rule of thumb: Opus for S3/S5/S7 if quality matters, Sonnet elsewhere.

## What to be skeptical of

- **Single-sample variance is high.** A single 5× gap between two configs can evaporate on re-run. The clearest lesson from removing `-think` variants is: don't trust one data point.
- **Our scenarios are biased toward backend Java/Spring.** `serena` might crush larger / more polymorphic codebases where its symbol graph pays off; we didn't test that.
- **Quality scoring is an LLM opinion.** Cross-model judging reduces bias but doesn't eliminate it. If you disagree with a judge verdict, read the `.diff.txt` — the raw evidence is cheap to inspect.
- **We only tested one codebase.** Run your own matrix on your own repo before committing to a config for team-wide use.
- **Verify tool calls, not just metrics.** The `-think` removal was only possible because we inspected session jsonls and saw 0 invocations. Always sanity-check `<cell>.metrics.json` tool histograms before drawing conclusions.
