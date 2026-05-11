# Config cheat-sheet

Exact MCP + permission surface per config. Each config is a `.claude/settings.json` that gets copied into the worktree.

## raw

```
MCPs:         context7
Tools:        Bash(mvn*), Bash(git*), Read, Grep, Glob, Edit, Write
Purpose:      Baseline — navigate by grep + read. Surprisingly good on rename refactors.
```

## lsp

```
MCPs:         context7
Plugins:      jdtls-lsp@claude-plugins-official
Tools:        LSP, mcp__LSP__*, mvn, git
Purpose:      Type-aware Java navigation. Good on bug fixes.
```

## code-graph

```
MCPs:         code-review-graph, context7
Tools:        mcp__code-review-graph__*, mvn, git
Purpose:      Structural relationship graph. 🥇 on simple bug fixes and small new features.
```

## serena

```
MCPs:         serena, context7
Tools:        mcp__serena__{find_symbol,find_referencing_symbols,get_symbols_overview,...}
Purpose:      Symbolic semantic navigation. Best on quality for refactors / renames.
```

## lsp-graph = lsp + code-graph

```
MCPs:         code-review-graph, context7
Plugins:      jdtls-lsp
Purpose:      Dual navigation, measures tool-stacking.
Signal:       Good quality on cross-stack; doesn't save tokens vs single-nav configs.
```

## Which to pick when

| Intent | Config |
|---|---|
| Absolute baseline | raw |
| Java bug fix | code-graph |
| Multi-file new feature | code-graph or lsp |
| Refactor existing code | code-graph |
| Rename across modules | raw or serena |
| Write new tests for existing flow | lsp-graph |
| Cross-stack greenfield (token) | lsp |
| Cross-stack greenfield (quality) | lsp-graph |
| Quality > cost | serena |

## Removed

The `sequential-thinking` MCP (and its variants `seq-thinking`, `lsp-think`, `graph-think`, `serena-think`) was dropped. Across every `-think` run on Sonnet 4.6 the `mcp__sequential-thinking__sequentialthinking` tool was invoked **0 times** — the model's built-in extended thinking covers the same ground without adding a tool round-trip. Apparent "gains" of `-think` variants in earlier matrices were run-to-run variance and sub-agent dispatch, not the MCP.
