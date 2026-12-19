#!/usr/bin/env bash
# matrix.sh <out-root> <runs> <ref>... : every case x driver x ref, <runs> times each.
# Runs EVAL_JOBS sessions at a time (default 4), then writes <out-root>/summary.md.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$1; n=$2; shift 2
mkdir -p "$root"
jobs=()
for ref in "$@"; do
  for c in ${EVAL_CASES:-$(ls "$here/cases")}; do
    for drv in ${EVAL_DRIVERS:-claude codex}; do
      for i in $(seq 1 "$n"); do
        jobs+=("$ref $c $drv $root/$(echo "$ref" | tr '/' '_')/$c/$drv-$i")
      done
    done
  done
done
printf '%s\n' "${jobs[@]}" | xargs -P "${EVAL_JOBS:-4}" -L 1 bash -c 'grep -qs "\"verdict\": \"ERROR\"" "$3/grade.json" && rm -rf "$3"; [ -f "$3/grade.json" ] || "'"$here"'/run.sh" "$0" "$1" "$2" "$3" || echo "run failed: $3" >&2'
python3 "$here/summarize.py" "$root" > "$root/summary.md"
cat "$root/summary.md"
