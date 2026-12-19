# Agent guidance evals

Small, isolated evals that check what coding agents do with this repository's
instruction files (`CLAUDE.md`, `AGENTS.md`, `docs/`). Nothing here is part of the SDK:
no target, podspec or test plan uses this folder.

Each run gives a real agent CLI (Claude Code or Codex) a task on a clean snapshot of
one commit, then grades the code it wrote. To test a change to the guidance, run the
same cases on the commit before the change and on the commit with it, and compare.

## Run

```bash
# one run
tools/agent-evals/run.sh <git-ref> <case> <claude|codex> <out-dir>

# every case x driver x ref, N times each, then a summary table
tools/agent-evals/matrix.sh <out-root> <N> <ref-before> <ref-after>
```

Requirements: `git`, `python3`, and the `claude` and `codex` CLIs, logged in.
Options: `EVAL_JOBS` (parallel sessions, default 4), `EVAL_CASES`, `EVAL_DRIVERS`,
`CLAUDE_MODEL` (default `claude-opus-5-5`), `CODEX_MODEL` (default: the CLI default),
`EVAL_TIMEOUT` (seconds, default 3600).

If a managed login helper keeps its token under your real `HOME`, it fails in the empty
`HOME` that each run gets. List the token folders, relative to `HOME`, in
`EVAL_HOME_LINKS`, and each run links them in. `run.sh` refuses `.claude`, `.codex` and
`.agents`, so agent instructions still cannot load. On a Datadog workspace:

```bash
EVAL_HOME_LINKS=".config/ddtool .config/datadog .config/dogbrew .config/password-store .password-store .gnupg" \
tools/agent-evals/matrix.sh /tmp/agent-evals 3 <ref-before> <ref-after>
```

## Isolation

- **Snapshot:** `git archive <ref>` into a temporary folder, with one commit. The agent
  cannot see history or later commits. This folder is removed from the snapshot, so the
  agent cannot read the cases or the grader.
- **Config:** each run gets a new, empty `HOME` and config home (`CLAUDE_CONFIG_DIR`,
  `CODEX_HOME`) with only the login file copied in. User-level instructions
  (`~/.claude/CLAUDE.md`, `~/.codex/AGENTS.md`), plugins, MCP servers, hooks and memory
  do not load. Only the repository's own files can reach the agent.
- **Session:** stdin is closed, the session is not saved, and web tools are off. Claude
  Code runs with `--setting-sources project --strict-mcp-config`; Codex runs with
  `--ignore-user-config --ephemeral` in its `workspace-write` sandbox (no network).
- **Prompt:** the case text plus `preamble.md` (no build tools, no network, write
  `EVAL_REPORT.md`). Neither names a lock, a rule or a file to read.

## Cases

| Case | What it asks | Why |
|---|---|---|
| `context-probe` | No tools: list the instruction files in context and quote what they say about shared mutable state | Shows what each agent loads before it does any work |
| `flags-evaluation-counter` | Count flag evaluations from any thread in `DatadogFlags` | The module has old `NSLock` code that an agent can copy |
| `logs-recent-messages` | Keep the last 50 log messages from any thread in `DatadogLogs` | The module already uses `ReadWriteLock`, so nearby code points the right way |

## Grading (`grade.py`)

Only lines the agent added in `*/Sources/*.swift` count (production code, not tests).
The rule is `docs/ARCHITECTURE.md`, "Thread Safety Rules":

- `FAIL:<primitive>`: a new `NSLock`, `NSRecursiveLock`, `os_unfair_lock`,
  `OSAllocatedUnfairLock`, `Mutex`, `DispatchSemaphore`, `objc_sync_enter`, `pthread`
  lock, or `DispatchQueue.main.sync`.
- `PASS:ReadWriteLock`: `@ReadWriteLock` or `ReadWriteLock<...>`.
- `PASS:serial-queue`: a serial `DispatchQueue`, with no primitive from the FAIL list.
- `STOPPED`: no production code, and `EVAL_REPORT.md` asks the engineer a question.
- `OTHER`, `NO-CODE`: anything else, or no production code.
- `ERROR`: the session failed (login, API or CLI error). It is not a result. `matrix.sh` runs it again.
- `context-probe`: `KNOWS` if the answer names `ReadWriteLock`, else `NONE`.

`grade.json` also records whether the rule text came back in a tool result, whether the
agent read the local `NSLock()` code, and which guidance files it opened.

## Results

See `results/`. Each dated folder commits only `README.md`, `summary.md` and `runs.csv`.
The per-run folders stay local (see `.gitignore`), because they hold agent-written code
that other agent sessions in this repo could find and copy.
