# S<N> — <short imperative title>

## Task

<1-3 sentence summary of what the agent should accomplish.>

## Scope / deliverables

<Specific list of files, types, endpoints, or behaviors the agent must produce. Be concrete. A good benchmark prompt is precise enough that two different agents can be graded on the same bar.>

## Constraints

- <Things the agent MUST NOT do: don't run mvn, don't add feature X, don't touch module Y>
- <Version pins or exact Maven/npm coords if the scenario requires a specific dependency>
- <Style preferences that carry across the project>

## Success gate (run by the harness, not the agent)

See `<scenario-id>.gate.sh` alongside this file. The gate script runs from the worktree root and must exit 0 for success.

**Do NOT run `mvn`, `npm`, `pytest`, or any long-running command yourself.** Make the code changes, verify your logic by reading the code, then stop.
