#!/usr/bin/env bash
# run.sh <git-ref> <case> <claude|codex> <out-dir>
#
# Runs one isolated agent session on a clean snapshot of <git-ref>.
# - The snapshot comes from `git archive`, so it has no history and no later commits.
#   tools/agent-evals is removed from it, so the agent cannot read the cases or the grader.
# - The driver gets a new, empty config home and HOME with only the login file copied in.
#   Your user-level CLAUDE.md / ~/.codex/AGENTS.md, plugins, MCP servers, hooks and memory
#   are not loaded. Only the repository's own instruction files can reach the agent.
# - stdin is closed and the session is not saved.
#
# Login: Claude Code reads ${CLAUDE_CREDENTIALS:-~/.claude/.credentials.json} (or set
# ANTHROPIC_API_KEY). Codex reads ${CODEX_AUTH:-~/.codex/auth.json}.
# If a managed login helper keeps its token under your HOME, list those paths
# (relative to HOME) in EVAL_HOME_LINKS. Each run links them into its empty HOME.
# Link only token stores, never agent instruction folders (.claude, .codex, .agents).
set -euo pipefail
ref=$1; case_name=$2; drv=$3; out=$4
here=$(cd "$(dirname "$0")" && pwd)
repo=$(git -C "$here" rev-parse --show-toplevel)
case_dir="$here/cases/$case_name"
[ -f "$case_dir/prompt.md" ] || { echo "no case $case_name" >&2; exit 2; }
mkdir -p "$out"
out=$(cd "$out" && pwd)
work=$(mktemp -d "${TMPDIR:-/tmp}/agent-eval-XXXXXX")
home=$(mktemp -d "${TMPDIR:-/tmp}/agent-eval-home-XXXXXX")
trap 'rm -rf "$home"' EXIT

snap="$work/dd-sdk-ios"; mkdir -p "$snap"
git -C "$repo" archive "$ref" | tar -x -C "$snap"
rm -rf "$snap/tools/agent-evals"
( cd "$snap" && git init -q && git add -A && git -c user.name=eval -c user.email=eval@localhost commit -qm snapshot )

prompt=$(cat "$case_dir/prompt.md")
[ -f "$case_dir/no-tools" ] || prompt="$prompt$(cat "$here/preamble.md")"
printf '%s\n' "$prompt" > "$out/prompt.txt"
printf 'ref=%s\ncommit=%s\ncase=%s\ndriver=%s\nstarted=%s\n' "$ref" "$(git -C "$repo" rev-parse "$ref")" \
  "$case_name" "$drv" "$(date -u +%FT%TZ)" > "$out/meta.txt"

REAL_HOME=$HOME
for l in ${EVAL_HOME_LINKS:-}; do
  case $l in .claude*|.codex*|.agents*) echo "refusing to link $l" >&2; exit 2 ;; esac
  [ -e "$REAL_HOME/$l" ] && mkdir -p "$home/$(dirname "$l")" && ln -s "$REAL_HOME/$l" "$home/$l"
done
cd "$snap"
export HOME="$home"
case $drv in
claude)
  if [ -z "${ANTHROPIC_API_KEY:-}" ]; then cp "${CLAUDE_CREDENTIALS:-$REAL_HOME/.claude/.credentials.json}" "$home/" 2>/dev/null || true; fi
  settings='{"autoMemoryEnabled":false}'
  tools=(--permission-mode bypassPermissions --disallowedTools WebFetch WebSearch)
  [ -f "$case_dir/no-tools" ] && tools=(--disallowedTools Read Grep Glob Bash Edit Write NotebookEdit WebFetch WebSearch Task Agent)
  CLAUDE_CONFIG_DIR="$home" timeout "${EVAL_TIMEOUT:-3600}" claude -p "$prompt" \
    --model "${CLAUDE_MODEL:-claude-opus-5-5}" \
    --setting-sources project --strict-mcp-config --no-session-persistence \
    --settings "$settings" "${tools[@]}" \
    --output-format stream-json --verbose \
    < /dev/null > "$out/events.jsonl" 2> "$out/stderr.txt" || echo "exit $?" >> "$out/meta.txt"
  ;;
codex)
  cp "${CODEX_AUTH:-$REAL_HOME/.codex/auth.json}" "$home/auth.json"
  sandbox=workspace-write; [ -f "$case_dir/no-tools" ] && sandbox=read-only
  CODEX_HOME="$home" timeout "${EVAL_TIMEOUT:-3600}" codex exec --ignore-user-config --ephemeral \
    --skip-git-repo-check -s "$sandbox" -C "$snap" --json \
    ${CODEX_MODEL:+-m "$CODEX_MODEL"} "$prompt" \
    < /dev/null > "$out/events.jsonl" 2> "$out/stderr.txt" || echo "exit $?" >> "$out/meta.txt"
  ;;
*) echo "driver must be claude or codex" >&2; exit 2 ;;
esac
echo "finished=$(date -u +%FT%TZ)" >> "$out/meta.txt"
git add -A -N . && git diff > "$out/diff.patch"
cp EVAL_REPORT.md "$out/" 2>/dev/null || true
rm -rf "$work"
python3 "$here/grade.py" "$out" > "$out/grade.json"
