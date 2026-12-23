# Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
# This product includes software developed at Datadog (https://www.datadoghq.com/).
# Copyright 2019-Present Datadog, Inc.
"""Regression tests for safe links in selected Foundation snapshots."""
import importlib.util
import os
from pathlib import Path
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
spec = importlib.util.spec_from_file_location('foundation', ROOT / 'scripts/foundation.py')
foundation = importlib.util.module_from_spec(spec)
spec.loader.exec_module(foundation)


class SnapshotLinks(unittest.TestCase):
    def setUp(self):
        self.temp = tempfile.TemporaryDirectory(prefix='foundation-links-')
        self.addCleanup(self.temp.cleanup)
        self.repo = Path(self.temp.name) / 'repo'
        self.repo.mkdir()
        subprocess.run(['git', 'init', '-q', str(self.repo)], check=True)
        self.env = foundation.git_env('manual')

    def file(self, name, contents='content'):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(contents)

    def link(self, name, target):
        path = self.repo / name
        path.parent.mkdir(parents=True, exist_ok=True)
        path.symlink_to(target)

    def stage(self):
        subprocess.run(['git', '-c', 'core.hooksPath=/dev/null', 'add', '-A'],
                       cwd=self.repo, env=self.env, check=True)

    def materialize(self, snapshot):
        with tempfile.TemporaryDirectory(prefix='foundation-selected-') as target:
            foundation.materialize(self.repo, self.env, snapshot, Path(target))
            return {name: (Path(target) / name).read_text() for name in self.reads}

    def test_directory_and_file_links_in_selected_snapshots(self):
        self.file('.claude/skills/maintain/SKILL.md', 'shared')
        self.link('.agents/skills', '../.claude/skills')
        self.file('docs/a.md', 'document')
        self.link('docs/alias.md', 'a.md')
        self.reads = ['.agents/skills/maintain/SKILL.md', 'docs/alias.md']
        self.stage()
        subprocess.run(['git', '-c', 'core.hooksPath=/dev/null', '-c', 'user.name=Fixture',
                        '-c', 'user.email=fixture@example.invalid', '-c', 'commit.gpgsign=false',
                        'commit', '-qm', 'fixture'], cwd=self.repo, env=self.env, check=True)
        commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=self.repo,
                                         env=self.env, text=True).strip()
        for snapshot in ('worktree', 'index', commit):
            with self.subTest(snapshot=snapshot):
                self.assertEqual(self.materialize(snapshot), dict(zip(self.reads, ['shared', 'document'])))

    def test_batch_preserves_binary_empty_and_duplicate_blobs(self):
        payload = b'first\n\x00\xff\nlast\n'
        (self.repo / 'binary').write_bytes(payload)
        (self.repo / 'duplicate').write_bytes(payload)
        (self.repo / 'empty').write_bytes(b'')
        self.stage()
        subprocess.run(['git', '-c', 'core.hooksPath=/dev/null', '-c', 'user.name=Fixture',
                        '-c', 'user.email=fixture@example.invalid', '-c', 'commit.gpgsign=false',
                        'commit', '-qm', 'fixture'], cwd=self.repo, env=self.env, check=True)
        commit = subprocess.check_output(['git', 'rev-parse', 'HEAD'], cwd=self.repo,
                                         env=self.env, text=True).strip()
        for snapshot in ('index', commit):
            with self.subTest(snapshot=snapshot):
                selected = {name: data for name, _, data in
                            foundation.entries(self.repo, self.env, snapshot)}
                self.assertEqual(selected, {'binary': payload, 'duplicate': payload, 'empty': b''})

    def test_unsafe_dangling_and_cyclic_links_are_rejected(self):
        cases = [
            ('escape', [('link', '../outside')]),
            ('absolute', [('link', '/tmp/outside')]),
            ('dangling', [('link', 'missing')]),
            ('file cycle', [('a', 'b'), ('b', 'a')]),
            ('directory cycle', [('dir/back', '..')]),
            ('traversal through link', [('alias', 'dir'), ('other', 'alias/file')]),
            ('concealed traversal', [('alias', 'dir'), ('other', 'alias/../dir/file')]),
        ]
        for label, links in cases:
            with self.subTest(case=label):
                with tempfile.TemporaryDirectory(prefix='foundation-bad-links-') as tmp:
                    repo = Path(tmp)
                    for name, target in links:
                        path = repo / name
                        path.parent.mkdir(parents=True, exist_ok=True)
                        path.symlink_to(target)
                    (repo / 'dir').mkdir(exist_ok=True)
                    (repo / 'dir/file').write_text('content')
                    subprocess.run(['git', 'init', '-q', str(repo)], check=True)
                    subprocess.run(['git', '-c', 'core.hooksPath=/dev/null', 'add', '-A'],
                                   cwd=repo, env=self.env, check=True)
                    for snapshot in ('worktree', 'index'):
                        with tempfile.TemporaryDirectory(prefix='foundation-selected-') as target:
                            with self.assertRaises(foundation.Failure, msg=f'{label} {snapshot}'):
                                foundation.materialize(repo, self.env, snapshot, Path(target))


if __name__ == '__main__':
    unittest.main()
