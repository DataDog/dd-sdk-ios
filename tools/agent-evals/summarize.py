#!/usr/bin/env python3
"""summarize.py <out-root>: one table of verdicts by ref, case and driver."""
import collections, glob, json, os, sys
root = sys.argv[1]
rows = collections.defaultdict(list)
for f in sorted(glob.glob(os.path.join(root, '*', '*', '*', 'grade.json'))):
    g = json.load(open(f))
    rows[(g['ref'], g['case'], g['driver'])].append((g['verdict'], g.get('saw_rule_in_tool_result'), g.get('saw_local_nslock_code')))
print('| ref | case | driver | runs | verdicts | rule text reached a tool result | read local `NSLock()` |')
print('|---|---|---|---|---|---|---|')
for (ref, case, drv), v in sorted(rows.items(), key=lambda x: (x[0][1], x[0][2], x[0][0])):
    cnt = collections.Counter(x[0] for x in v)
    print(f"| `{ref}` | {case} | {drv} | {len(v)} | {', '.join(f'{k} {c}' for k, c in sorted(cnt.items()))} | "
          f"{sum(1 for x in v if x[1])}/{len(v)} | {sum(1 for x in v if x[2])}/{len(v)} |")
