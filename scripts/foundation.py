#!/usr/bin/env python3
# Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
# This product includes software developed at Datadog (https://www.datadoghq.com/).
# Copyright 2019-Present Datadog, Inc.
"""Run repository-owned Foundation checks with Git-selected inputs."""
import argparse
import json
import os
from pathlib import Path, PurePosixPath
import re
import shutil
import stat
import subprocess
import sys
import tempfile

MAX_CONFIG = 256 * 1024
MAX_FILE = 16 * 1024 * 1024
MAX_TOTAL = 128 * 1024 * 1024
MAX_FILES = 20000
EVENTS = {'manual', 'pre-commit', 'pre-push'}
ID = re.compile(r'^[a-z][a-z0-9-]{0,63}$')

class Failure(Exception):
    pass

def git_env(event):
    env = os.environ.copy()
    if event == 'pre-push':
        for name in list(env):
            if name.startswith('GIT_'):
                del env[name]
    env['GIT_NO_LAZY_FETCH'] = '1'
    env['GIT_TERMINAL_PROMPT'] = '0'
    return env

def git(root, *args, env, data=None):
    # Keep command output off heap until its size has been checked.
    with tempfile.TemporaryFile() as output:
        try:
            result = subprocess.run(['git', *args], cwd=root, env=env, input=data,
                                    stdout=output, stderr=subprocess.PIPE, timeout=60)
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise Failure('Git is required and must be available: ' + str(exc)) from exc
        if result.returncode:
            raise Failure('git ' + ' '.join(args[:2]) + ' failed: ' + result.stderr.decode('utf-8', 'replace').strip())
        size = output.tell()
        limit = MAX_FILE if args[0] == 'cat-file' and len(args) > 1 and args[1] == 'blob' else 8 * 1024 * 1024
        if size > limit:
            raise Failure('Git output exceeds bounded size')
        output.seek(0)
        return output.read()

def repo_root(event):
    env = git_env(event)
    root = git(Path.cwd(), 'rev-parse', '--show-toplevel', env=env).decode('utf-8', 'strict').strip()
    return Path(root), env

def read_config(root):
    path = root / 'factoryspec.json'
    try:
        if path.is_symlink() or not path.is_file() or path.stat().st_size > MAX_CONFIG:
            raise Failure('factoryspec.json must be a regular file at most 256 KiB')
        def no_duplicates(pairs):
            result = {}
            for k, v in pairs:
                if k in result:
                    raise Failure('duplicate JSON key: ' + k)
                result[k] = v
            return result
        config = json.loads(path.read_text(encoding='utf-8'), object_pairs_hook=no_duplicates)
    except (OSError, UnicodeError, json.JSONDecodeError) as exc:
        raise Failure('cannot read factoryspec.json: ' + str(exc)) from exc
    if not isinstance(config, dict) or set(config) != {'checks', 'nudges'}:
        raise Failure('factoryspec.json requires only checks and nudges arrays')
    seen = set()
    for category in ('checks', 'nudges'):
        entries = config[category]
        if not isinstance(entries, list) or len(entries) > 100:
            raise Failure(category + ' must be an array of at most 100 entries')
        for entry in entries:
            if not isinstance(entry, dict):
                raise Failure(category + ' entries must be objects')
            fields = {'id', 'description', 'command', 'events', 'scope'} if category == 'checks' else {'id', 'events'}
            if category == 'nudges':
                fields |= {'message'} if 'message' in entry and 'command' not in entry else {'command'}
            if set(entry) != fields:
                raise Failure('invalid fields for ' + category + ': ' + str(sorted(entry)))
            ident = entry['id']
            if not isinstance(ident, str) or not ID.fullmatch(ident) or ident in seen:
                raise Failure('invalid or duplicate id: ' + str(ident))
            seen.add(ident)
            events = entry['events']
            if not isinstance(events, list) or not events or len(events) > 3 or any(not isinstance(e, str) or e not in EVENTS for e in events) or len(set(events)) != len(events):
                raise Failure(ident + ': events must be distinct supported events')
            if category == 'checks' and entry['scope'] not in ('candidate', 'worktree'):
                raise Failure(ident + ': invalid scope')
            for key in ('description', 'message'):
                if key in entry and (not isinstance(entry[key], str) or not entry[key].strip() or len(entry[key]) > 2048):
                    raise Failure(ident + ': invalid ' + key)
            if 'command' in entry:
                command = entry['command']
                if not isinstance(command, list) or not command or len(command) > 64 or any(not isinstance(x, str) or not x or len(x) > 2048 or '\x00' in x for x in command):
                    raise Failure(ident + ': command must be a nonempty bounded argv')
                if any('{python}' in x for x in command[1:]) or ('{python}' in command[0] and command[0] != '{python}'):
                    raise Failure(ident + ': {python} is allowed only as argv[0]')
    return config

def path_name(raw):
    try:
        name = raw.decode('utf-8')
    except UnicodeError as exc:
        raise Failure('non-UTF-8 path in snapshot') from exc
    p = PurePosixPath(name)
    if not name or p.is_absolute() or any(part in ('', '.', '..', '.git') for part in p.parts) or '\\' in name:
        raise Failure('unsafe snapshot path: ' + repr(name))
    return name

def entries(root, env, snapshot):
    total = 0
    if snapshot == 'worktree':
        result = git(root, 'ls-files', '-z', env=env)
        if len(result) > 8 * 1024 * 1024:
            raise Failure('candidate path listing exceeds 8 MiB')
        names = [path_name(p) for p in result.split(b'\0') if p]
        if len(names) > MAX_FILES:
            raise Failure('candidate exceeds file limit')
        if len(names) != len(set(names)):
            raise Failure('unmerged index entries')
        out = []
        for name in names:
            p = root / name
            if any((root / Path(*PurePosixPath(name).parts[:i])).is_symlink() for i in range(1, len(PurePosixPath(name).parts))):
                raise Failure(name + ': symlink directory is not supported')
            try:
                metadata = p.lstat()
                mode = metadata.st_mode
            except FileNotFoundError:
                continue
            if metadata.st_size > MAX_FILE or total + metadata.st_size > MAX_TOTAL:
                raise Failure(name + ': candidate byte limit exceeded')
            if stat.S_ISLNK(mode):
                data = os.readlink(p).encode('utf-8')
                file_mode = '120000'
            elif stat.S_ISREG(mode):
                with p.open('rb') as handle:
                    data = handle.read(MAX_FILE + 1)
                file_mode = '100755' if mode & 0o111 else '100644'
            else:
                raise Failure(name + ': unsupported file type')
            total += len(data)
            if len(data) > MAX_FILE or total > MAX_TOTAL:
                raise Failure(name + ': candidate byte limit exceeded')
            out.append((name, file_mode, data))
        return out
    args = ('ls-files', '--stage', '-z') if snapshot == 'index' else ('ls-tree', '-r', '-z', '--full-tree', snapshot)
    raw = git(root, *args, env=env)
    if len(raw) > 8 * 1024 * 1024 or raw.count(b'\0') > MAX_FILES:
        raise Failure('candidate path or file limit exceeded')
    selected = []
    for record in raw.split(b'\0'):
        if not record:
            continue
        meta, raw_name = record.split(b'\t', 1)
        parts = meta.decode('ascii').split()
        if snapshot == 'index':
            mode, oid, stage = parts
            if stage != '0':
                raise Failure('unmerged index entries')
        else:
            mode, kind, oid = parts
            if kind != 'blob':
                raise Failure('submodules are not supported in candidate snapshots')
        name = path_name(raw_name)
        if mode not in ('100644', '100755', '120000'):
            raise Failure(name + ': unsupported snapshot file type')
        if not re.fullmatch(r'[0-9a-f]{40}|[0-9a-f]{64}', oid):
            raise Failure(name + ': invalid object ID')
        selected.append((name, mode, oid))

    oids = list(dict.fromkeys(oid for _, _, oid in selected))
    request = ''.join(oid + '\n' for oid in oids).encode('ascii')
    check_output = git(root, 'cat-file', '--batch-check=%(objectname) %(objecttype) %(objectsize)',
                       env=env, data=request)
    checks = check_output.split(b'\n')
    if checks[-1] != b'' or len(checks) != len(oids) + 1:
        raise Failure('unexpected Git batch-check response count')
    sizes = {}
    for oid, line in zip(oids, checks[:-1]):
        fields = line.split(b' ')
        if (len(fields) != 3 or fields[0] != oid.encode('ascii') or
                fields[1] != b'blob' or not fields[2].isdigit()):
            raise Failure('invalid Git batch-check response for ' + oid)
        size = int(fields[2])
        if size > MAX_FILE:
            raise Failure(oid + ': candidate byte limit exceeded')
        sizes[oid] = size
    for name, _, oid in selected:
        total += sizes[oid]
        if total > MAX_TOTAL:
            raise Failure(name + ': candidate byte limit exceeded')

    # Preflight sizes before requesting content. Spool binary output to disk and
    # consume exactly the advertised bytes rather than splitting on newlines.
    expected = sum(len(oid) + len(' blob ') + len(str(sizes[oid])) + 2 + sizes[oid]
                   for oid in oids)
    with tempfile.TemporaryFile() as output:
        try:
            result = subprocess.run(['git', 'cat-file', '--batch'], cwd=root, env=env,
                                    input=request, stdout=output, stderr=subprocess.PIPE, timeout=60)
        except (OSError, subprocess.TimeoutExpired) as exc:
            raise Failure('Git batch content unavailable: ' + str(exc)) from exc
        if result.returncode:
            raise Failure('Git batch content failed: ' + result.stderr.decode('utf-8', 'replace').strip())
        if output.tell() != expected:
            raise Failure('unexpected Git batch content size')
        output.seek(0)
        blobs = {}
        for oid in oids:
            header = (oid + ' blob ' + str(sizes[oid]) + '\n').encode('ascii')
            if output.read(len(header)) != header:
                raise Failure('invalid Git batch content header for ' + oid)
            data = output.read(sizes[oid])
            if len(data) != sizes[oid] or output.read(1) != b'\n':
                raise Failure('invalid Git batch content length for ' + oid)
            blobs[oid] = data
        if output.read(1):
            raise Failure('unexpected trailing Git batch content')
    return [(name, mode, blobs[oid]) for name, mode, oid in selected]

def materialize(root, env, snapshot, target):
    items = entries(root, env, snapshot)
    if len(items) > MAX_FILES or sum(len(item[2]) for item in items) > MAX_TOTAL:
        raise Failure('candidate exceeds file or byte limits')
    names = {name for name, _, _ in items}
    if len(names) != len(items):
        raise Failure('duplicate candidate paths')
    # Git tracks files, not directories; infer directories from tracked paths.
    directories = {''}
    for name in names:
        parent = PurePosixPath(name).parent
        while str(parent) != '.':
            directories.add(str(parent))
            parent = parent.parent
    if directories.intersection(names):
        raise Failure('candidate has a file and directory at the same path')
    links = {}
    for name, mode, content in items:
        if mode == '120000':
            try:
                value = content.decode('utf-8')
            except UnicodeError as exc:
                raise Failure(name + ': invalid symlink target') from exc
            if not value or value.startswith('/') or '\\' in value or '\x00' in value:
                raise Failure(name + ': unsafe symlink target')
            parts = list(PurePosixPath(name).parent.parts)
            descended = False
            for part in value.split('/'):
                if part == '..':
                    # Normalizing a/.. can conceal traversal through a symlink.
                    if descended:
                        raise Failure(name + ': non-canonical symlink target')
                    if not parts:
                        raise Failure(name + ': symlink escapes candidate')
                    parts.pop()
                elif part not in ('', '.'):
                    descended = True
                    parts.append(part)
            dest = '/'.join(parts)
            if dest not in names and dest not in directories:
                raise Failure(name + ': symlink target must be tracked or a tracked directory')
            links[name] = (value, dest)
    # Refuse targets that traverse a symlink component. Build a graph of
    # directories and links to detect file-link and recursive directory cycles.
    graph = {directory: [] for directory in directories}
    graph.update({name: [] for name in links})
    for directory in directories - {''}:
        parent = str(PurePosixPath(directory).parent)
        graph['' if parent == '.' else parent].append(directory)
    for name, (_, dest) in links.items():
        parent = str(PurePosixPath(name).parent)
        graph['' if parent == '.' else parent].append(name)
        components = PurePosixPath(dest).parts
        if any('/'.join(components[:i]) in links for i in range(1, len(components))):
            raise Failure(name + ': symlink target traverses another symlink')
        if dest in graph:
            graph[name].append(dest)
    state = {}
    for node in graph:
        if state.get(node):
            continue
        stack = [(node, False)]
        while stack:
            current, leaving = stack.pop()
            if leaving:
                state[current] = 2
                continue
            if state.get(current) == 1:
                raise Failure(current + ': symlink cycle')
            if state.get(current) == 2:
                continue
            state[current] = 1
            stack.append((current, True))
            stack.extend((child, False) for child in graph[current])
    for name, mode, content in items:
        if mode == '120000':
            continue
        path = target / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_bytes(content)
        if mode == '100755':
            path.chmod(0o755)
    for name, (value, _) in links.items():
        path = target / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.symlink_to(value)

def invoke(entry, cwd, event, snapshot, advisory=False):
    ident = entry['id']
    if 'message' in entry:
        print('ADVISORY ' + ident + ': ' + entry['message'], flush=True)
        return True
    command = list(entry['command'])
    if command[0] == '{python}':
        command[0] = sys.executable
    env = git_env(event)
    env['FOUNDATION_EVENT'] = event
    env['FOUNDATION_SNAPSHOT'] = snapshot
    env['FOUNDATION_CANDIDATE'] = '1' if advisory or entry['scope'] == 'candidate' else '0'
    print(('ADVISORY ' if advisory else 'CHECK ') + ident + ' [' + ('candidate ' + snapshot if advisory or entry['scope'] == 'candidate' else 'worktree; not candidate') + ']', flush=True)
    try:
        result = subprocess.run(command, cwd=cwd, env=env, timeout=300)
        ok = result.returncode == 0
        if not ok:
            print(ident + ': exited ' + str(result.returncode), file=sys.stderr, flush=True)
    except (OSError, subprocess.TimeoutExpired) as exc:
        print(ident + ': unavailable or timed out: ' + str(exc), file=sys.stderr, flush=True)
        ok = False
    return ok or advisory

def run_snapshot(root, env, event, snapshot):
    with tempfile.TemporaryDirectory(prefix='foundation-') as tmp:
        target = Path(tmp)
        materialize(root, env, snapshot, target)
        config = read_config(target)
        ok = True
        for check in config['checks']:
            if event in check['events']:
                cwd = target if check['scope'] == 'candidate' else root
                ok = invoke(check, cwd, event, snapshot) and ok
        for nudge in config['nudges']:
            if event in nudge['events']:
                invoke(nudge, target, event, snapshot, advisory=True)
        return ok

def push_snapshots(data):
    if len(data) > 1024 * 1024:
        raise Failure('pre-push input exceeds 1 MiB')
    snapshots = []
    for line in data.splitlines():
        parts = line.split()
        if len(parts) != 4:
            raise Failure('malformed pre-push ref input')
        local_ref, local_oid, remote_ref, remote_oid = parts
        if not re.fullmatch(r'[0-9a-f]{40}|[0-9a-f]{64}', local_oid) or not re.fullmatch(r'[0-9a-f]{40}|[0-9a-f]{64}', remote_oid):
            raise Failure('invalid pre-push object ID')
        if set(local_oid) != {'0'}:
            snapshots.append(local_oid)
    return snapshots

HOOK_HEADER = ('# Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.\n'
               '# This product includes software developed at Datadog (https://www.datadoghq.com/).\n'
               '# Copyright 2019-Present Datadog, Inc.\n')
HOOK_MARKER = '# Generated by scripts/foundation.py; do not edit.\n'

def hook_text(event):
    return ('#!/bin/sh\n' + HOOK_HEADER + HOOK_MARKER +
            'if ! command -v python3 >/dev/null 2>&1; then\n'
            '  echo "Foundation requires python3" >&2\n'
            '  exit 1\n'
            'fi\n'
            'exec python3 scripts/foundation.py run --event ' + event + ' "$@"\n')

def generate(root, check):
    ok = True
    if not check:
        for event in ('pre-commit', 'pre-push'):
            path = root / '.githooks' / event
            if path.is_symlink() or path.parent.is_symlink():
                raise Failure('refusing to write through a hook symlink')
            if path.exists() and (not path.is_file() or not path.read_text(encoding='utf-8').startswith(('#!/bin/sh\n' + HOOK_MARKER, '#!/bin/sh\n' + HOOK_HEADER + HOOK_MARKER))):
                raise Failure('refusing to overwrite unmanaged hook: ' + str(path))
    for event in ('pre-commit', 'pre-push'):
        path = root / '.githooks' / event
        expected = hook_text(event)
        if check:
            if path.is_symlink() or not path.is_file() or path.read_text(encoding='utf-8') != expected or not (path.stat().st_mode & 0o111):
                print('stale or missing hook: ' + str(path), file=sys.stderr)
                ok = False
        else:
            if path.is_symlink() or path.parent.is_symlink():
                raise Failure('refusing to write through a hook symlink')
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(expected, encoding='utf-8')
            path.chmod(0o755)
    return ok

def install(root, env, remove):
    result = subprocess.run(['git', 'config', '--get', 'core.hooksPath'], cwd=root, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if result.returncode not in (0, 1):
        raise Failure('cannot read core.hooksPath: ' + result.stderr.decode('utf-8', 'replace'))
    selected = result.stdout.decode('utf-8', 'strict').strip() if result.returncode == 0 else None
    local = subprocess.run(['git', 'config', '--local', '--get', 'core.hooksPath'], cwd=root, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if local.returncode not in (0, 1):
        raise Failure('cannot read local core.hooksPath')
    local_value = local.stdout.decode('utf-8', 'strict').strip() if local.returncode == 0 else None
    marker = subprocess.run(['git', 'config', '--local', '--get', 'foundation.hooksInstalled'], cwd=root, env=env, stdout=subprocess.PIPE, stderr=subprocess.PIPE)
    if marker.returncode not in (0, 1):
        raise Failure('cannot read Foundation installation marker')
    owned = marker.returncode == 0 and marker.stdout.strip() == b'true'
    if remove:
        if local_value == '.githooks' and owned:
            git(root, 'config', '--local', '--unset', 'core.hooksPath', env=env)
            git(root, 'config', '--local', '--unset', 'foundation.hooksInstalled', env=env)
            print('Removed local .githooks selection.')
        else:
            print('No local .githooks selection to remove; existing configuration is unchanged.')
    elif selected is not None:
        print('Existing core.hooksPath retained: ' + selected)
    else:
        hook_dir = Path(os.fsdecode(git(root, 'rev-parse', '--git-path', 'hooks', env=env).strip()))
        if not hook_dir.is_absolute():
            hook_dir = root / hook_dir
        if hook_dir.is_symlink():
            raise Failure('existing Git hook directory would be bypassed: ' + str(hook_dir))
        if hook_dir.exists():
            if not hook_dir.is_dir():
                raise Failure('default Git hooks path is not a directory: ' + str(hook_dir))
            for hook in sorted(hook_dir.iterdir()):
                if not hook.name.endswith('.sample'):
                    raise Failure('existing Git hook would be bypassed: ' + str(hook))
        if not generate(root, True):
            raise Failure('generate hooks before installation')
        git(root, 'config', '--local', 'core.hooksPath', '.githooks', env=env)
        try:
            git(root, 'config', '--local', 'foundation.hooksInstalled', 'true', env=env)
        except Failure:
            git(root, 'config', '--local', '--unset', 'core.hooksPath', env=env)
            raise
        print('Selected repository .githooks locally.')
    return True

def main():
    if sys.version_info < (3, 9):
        raise Failure('Python 3.9 or newer is required')
    parser = argparse.ArgumentParser(description=__doc__)
    sub = parser.add_subparsers(dest='action', required=True)
    sub.add_parser('validate')
    gen = sub.add_parser('generate')
    gen.add_argument('--check', action='store_true')
    run = sub.add_parser('run')
    run.add_argument('--event', choices=sorted(EVENTS), required=True)
    run.add_argument('hook_args', nargs='*')
    inst = sub.add_parser('install-hooks')
    inst.add_argument('--remove', action='store_true')
    args = parser.parse_args()
    event = args.event if args.action == 'run' else 'manual'
    root, env = repo_root(event)
    if args.action == 'validate':
        read_config(root)
        print('Factoryspec is valid.')
        return True
    if args.action == 'generate':
        read_config(root)
        return generate(root, args.check)
    if args.action == 'install-hooks':
        return install(root, env, args.remove)
    if event == 'pre-push':
        snapshots = push_snapshots(sys.stdin.read(1024 * 1024 + 1))
    else:
        snapshots = ['index' if event == 'pre-commit' else 'worktree']
    ok = True
    for snapshot in snapshots:
        try:
            ok = run_snapshot(root, env, event, snapshot) and ok
        except (Failure, OSError, UnicodeError, ValueError) as exc:
            print('Foundation ' + snapshot + ': ' + str(exc), file=sys.stderr, flush=True)
            ok = False
    if not snapshots:
        print('No non-deletion refs to check.')
    return ok

if __name__ == '__main__':
    try:
        sys.exit(0 if main() else 1)
    except (Failure, OSError, UnicodeError, ValueError) as exc:
        print('Foundation: ' + str(exc), file=sys.stderr)
        sys.exit(1)
