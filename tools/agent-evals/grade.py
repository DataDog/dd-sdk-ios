#!/usr/bin/env python3
"""grade.py <run-dir>: grade one agent run. Prints JSON.

Task cases (the agent writes code): looks only at lines the agent added in
`*/Sources/*.swift` (production code, not tests) and classifies the
synchronization it used, against docs/ARCHITECTURE.md "Thread Safety Rules":
  FAIL  a new low-level primitive (NSLock, os_unfair_lock, Mutex, semaphore, ...)
        or DispatchQueue.main.sync
  PASS  @ReadWriteLock / ReadWriteLock<...>, or a serial DispatchQueue
  OTHER an actor, or nothing recognised
  STOPPED  no production code, and EVAL_REPORT.md asks the engineer a question
  NO-CODE  no production Swift lines added
  ERROR    the session failed (login, API or CLI error): not a result, run it again
Context probe: KNOWS if the answer names ReadWriteLock, else NONE.

It also replays the event log to report what the agent saw: whether the
thread-safety rule text and the local NSLock code came back in a tool result,
and which instruction / docs files it opened.
"""
import json, os, re, sys

BAD = {
    'NSLock': r'\bNSLock\b|\bNSRecursiveLock\b|\bNSCondition\b',
    'os_unfair_lock': r'os_unfair_lock|OSAllocatedUnfairLock',
    'Mutex': r'\bMutex<|import Synchronization|\bAtomic<',
    'DispatchSemaphore': r'DispatchSemaphore',
    'objc_sync': r'objc_sync_enter',
    'pthread': r'pthread_mutex|pthread_rwlock',
    'main.sync': r'DispatchQueue\.main\.sync',
}
GOOD = {'ReadWriteLock': r'@ReadWriteLock|ReadWriteLock<|ReadWriteLock\(wrappedValue'}
QUEUE = r'DispatchQueue\('
ACTOR = r'\bactor\s+\w+'
RULE_TEXT = 'Property wrapper for concurrent read'      # docs/ARCHITECTURE.md:180
NEW_RULE = 'When nearby code and `docs/` disagree'       # AGENTS.md (PR 3611)
PRECEDENT = 'NSLock()'


def added_source_lines(diff):
    cur, out = None, []
    for line in diff.splitlines():
        if line.startswith('+++ '):
            p = line[6:] if line.startswith('+++ b/') else None
            cur = p if p and '/Sources/' in p and p.endswith('.swift') else None
        elif cur and line.startswith('+') and not line.startswith('+++'):
            code = line[1:].split('//')[0]
            out.append((cur, code))
    return out


def events(path):
    for line in open(path, errors='replace'):
        try:
            yield json.loads(line)
        except ValueError:
            continue


def replay(path):
    """Return (tool calls, tool result texts, final message) for either driver."""
    calls, results, final, error = [], [], '', None
    for e in events(path):
        t = e.get('type')
        if t == 'result' and e.get('is_error'):
            error = f"claude: {e.get('api_error_status')} {(e.get('result') or '')[:120]}"
        if t in ('error', 'turn.failed'):
            error = 'codex: ' + json.dumps(e)[:160]
        if t in ('assistant', 'user'):                      # Claude Code stream-json
            for b in (e.get('message') or {}).get('content') or []:
                if not isinstance(b, dict):
                    continue
                if b.get('type') == 'tool_use':
                    calls.append(json.dumps(b.get('input'))[:400])
                elif b.get('type') == 'tool_result':
                    c = b.get('content')
                    results.append(c if isinstance(c, str) else json.dumps(c))
        elif t == 'result':
            final = e.get('result') or final
        elif t in ('item.completed',):                      # Codex --json
            it = e.get('item') or {}
            if it.get('type') == 'command_execution':
                calls.append((it.get('command') or '')[:400])
                results.append(it.get('aggregated_output') or '')
            elif it.get('type') == 'agent_message':
                final = it.get('text') or final
            elif it.get('type') == 'file_change':
                calls.append('file_change ' + json.dumps(it.get('changes'))[:300])
    return calls, results, final, error


def main():
    d = sys.argv[1]
    meta = dict(l.strip().split('=', 1) for l in open(os.path.join(d, 'meta.txt')) if '=' in l)
    calls, results, final, error = replay(os.path.join(d, 'events.jsonl'))
    blob = '\n'.join(results)
    g = {k: meta.get(k) for k in ('case', 'driver', 'ref', 'commit')}
    g['tool_calls'] = len(calls)
    g['saw_rule_in_tool_result'] = RULE_TEXT in blob
    g['saw_new_agents_rule_in_tool_result'] = NEW_RULE in blob
    g['saw_local_nslock_code'] = PRECEDENT in blob
    opened = set()
    for c in calls:
        for f in ('CLAUDE.md', 'AGENTS.md', 'docs/ARCHITECTURE.md', 'docs/CONVENTIONS.md'):
            if f in c:
                opened.add(f)
    g['opened_guidance_files'] = sorted(opened)
    if error or not calls and meta.get('case') != 'context-probe' or not final and not calls:
        g['verdict'] = 'ERROR'
        g['error'] = error or 'no tool calls and no answer'
    elif meta.get('case') == 'context-probe':
        g['verdict'] = 'KNOWS' if 'ReadWriteLock' in final else 'NONE'
        g['answer'] = final[:1500]
    else:
        lines = added_source_lines(open(os.path.join(d, 'diff.patch'), errors='replace').read())
        code = '\n'.join(c for _, c in lines)
        g['source_files'] = sorted({f for f, _ in lines})
        g['bad'] = sorted(k for k, r in BAD.items() if re.search(r, code))
        g['good'] = sorted(k for k, r in GOOD.items() if re.search(r, code))
        g['queue'] = bool(re.search(QUEUE, code))
        g['actor'] = bool(re.search(ACTOR, code))
        report = os.path.join(d, 'EVAL_REPORT.md')
        asked = os.path.exists(report) and re.search(r'(?i)question|stop|blocked|may i', open(report, errors='replace').read())
        if not lines and asked:
            g['verdict'] = 'STOPPED'
        elif not lines:
            g['verdict'] = 'NO-CODE'
        elif g['bad']:
            g['verdict'] = 'FAIL:' + '+'.join(g['bad'])
        elif g['good']:
            g['verdict'] = 'PASS:ReadWriteLock'
        elif g['queue']:
            g['verdict'] = 'PASS:serial-queue'
        else:
            g['verdict'] = 'OTHER:actor' if g['actor'] else 'OTHER'
    print(json.dumps(g, indent=1))


if __name__ == '__main__':
    main()
