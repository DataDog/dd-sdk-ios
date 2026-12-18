#!/usr/bin/env python3
# Unless explicitly stated otherwise, all files in this repository are licensed under the
# Apache License Version 2.0. This product includes software developed at Datadog
# (https://www.datadoghq.com/). Copyright 2025-Present Datadog, Inc.
"""PROTOTYPE: copy the pinned RC detached-signature vectors from ffe-system-test-data.

Source: `response-signing/rc-detached/` at COMMIT, plus LICENSE and NOTICE.
Destination: `Tests/Fixtures/rc-detached/` (committed), with SOURCE.json (commit and SHA-256 of each file).
The `keys/` folder (test private keys) is never copied: dd-sdk-ios is public.
The script never edits imported files. Change the vectors in ffe-system-test-data, then move COMMIT.

Usage:
  sync-rc-detached-vectors.py                    # fetch COMMIT and write the snapshot
  sync-rc-detached-vectors.py --source <checkout> # read a local ffe-system-test-data checkout
  sync-rc-detached-vectors.py --verify           # check the snapshot against SOURCE.json, no network
"""
import argparse
import hashlib
import json
import shutil
import subprocess
import tempfile
from pathlib import Path

REPOSITORY = 'https://github.com/DataDog/ffe-system-test-data.git'
COMMIT = '44876adc6b41a57a267443b8c91925ff6c828513'
PREFIX = 'response-signing/rc-detached/'
EXTRA = {'LICENSE': 'LICENSE', 'NOTICE': 'NOTICE'}
EXCLUDED = ('keys/',)
DESTINATION = Path(__file__).resolve().parent / 'Tests' / 'Fixtures' / 'rc-detached'


def git(repo, *args):
    return subprocess.check_output(['git', '-C', str(repo), *args])


def snapshot(repo):
    files = {}
    for entry in git(repo, 'ls-tree', '-rz', '--full-tree', COMMIT).split(b'\0'):
        if not entry:
            continue
        metadata, raw = entry.split(b'\t', 1)
        path = raw.decode()
        if path in EXTRA:
            target = EXTRA[path]
        elif path.startswith(PREFIX):
            target = path[len(PREFIX):]
            if target.startswith(EXCLUDED):
                continue
        else:
            continue
        mode, kind, blob = metadata.decode().split()
        if kind != 'blob' or mode not in {'100644', '100755'}:
            raise ValueError('Fixture entries must be ordinary files: ' + path)
        files[target] = git(repo, 'cat-file', 'blob', blob)
    if 'vectors.json' not in files:
        raise ValueError('vectors.json is missing at ' + COMMIT)
    return files


def source_json(files):
    return (json.dumps({
        'repository': REPOSITORY,
        'commit': COMMIT,
        'prefix': PREFIX,
        'excluded': list(EXCLUDED),
        'files': {p: hashlib.sha256(v).hexdigest() for p, v in sorted(files.items())},
    }, indent=2) + '\n').encode()


def read_destination():
    return {p.relative_to(DESTINATION).as_posix(): p.read_bytes()
            for p in DESTINATION.rglob('*') if p.is_file() and p.name != '.DS_Store'}


def verify():
    content = read_destination()
    metadata = json.loads(content.pop('SOURCE.json'))
    hashes = {p: hashlib.sha256(v).hexdigest() for p, v in sorted(content.items())}
    if metadata['commit'] != COMMIT or hashes != metadata['files']:
        raise SystemExit('rc-detached snapshot differs from the pin; run without --verify')
    if any(p.startswith(EXCLUDED) for p in content):
        raise SystemExit('rc-detached snapshot must not contain keys/')
    print(f'Verified rc-detached: {len(content)} files at {COMMIT}')


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--source', type=Path, help='Local ffe-system-test-data checkout that contains COMMIT')
    parser.add_argument('--verify', action='store_true', help='Verify the snapshot without network access')
    args = parser.parse_args()
    if args.verify:
        return verify()
    with tempfile.TemporaryDirectory() as temp:
        repo = args.source
        if repo is None:
            repo = Path(temp) / 'source'
            subprocess.run(['git', 'init', '-q', str(repo)], check=True)
            subprocess.run(['git', '-C', str(repo), 'fetch', '-q', '--depth=1', REPOSITORY, COMMIT], check=True)
        files = snapshot(repo)
    if DESTINATION.exists():
        shutil.rmtree(DESTINATION)
    for path, content in files.items():
        output = DESTINATION / path
        output.parent.mkdir(parents=True, exist_ok=True)
        output.write_bytes(content)
    (DESTINATION / 'SOURCE.json').write_bytes(source_json(files))
    print(f'Wrote rc-detached: {len(files)} files at {COMMIT}')


if __name__ == '__main__':
    main()
