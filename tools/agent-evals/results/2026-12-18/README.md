# Results, 2026-12-18

- Refs: `d3e7537441` (develop, before this PR) and `153d968c28` (this PR, without `tools/agent-evals`).
- Drivers: Claude Code 2.1.296 (`claude-opus-5-5`) and Codex CLI 0.169.0, default model.
- 3 runs per cell.
- No run ended in `ERROR`.

See `summary.md` for the table and `runs.csv` for one line per run. The per-run folders (`grade.json`, `diff.patch`, `EVAL_REPORT.md` and the event log) are not committed. They hold agent-written Swift code, which other agent sessions in this repo could find and copy.

## What the data shows

1. **Context gap: shown.** On develop, no agent can name the thread-safety rule from the files it loads (Claude Code NONE 3/3, Codex NONE 3/3). With this PR, both agents name `@ReadWriteLock` (KNOWS 3/3 each).
2. **Lock choice: no difference seen.** Every run that wrote code used `ReadWriteLock`, on develop and on this PR (20 of 20). No run used `NSLock` or another primitive that the rule does not allow.
3. **Agents find the rule or the pattern by reading.** On develop, agents reached `docs/ARCHITECTURE.md` or copied nearby `ReadWriteLock` code. This explains result 2.
4. **Codex stops on the Xcode skill.** Codex wrote no code in 4 of 12 task runs (2 on develop, 2 on this PR). Each time it quoted `.claude/skills/xcode-file-management/SKILL.md`, which says to stop when the `mcp__xcode__*` tools are missing. Claude Code did not stop in any run.

## Limits

- Two tasks, two modules, 3 runs per cell. A small sample cannot show a low failure rate.
- No build or test run. The grader reads only added lines in `*/Sources/*.swift`.
