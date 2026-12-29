#!/usr/bin/env python3
# Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
# This product includes software developed at Datadog (https://www.datadoghq.com/).
# Copyright 2019-Present Datadog, Inc.
"""Check local Markdown links in the selected, materialized tracked snapshot."""
from pathlib import Path
import os
import re
import sys
from urllib.parse import unquote, urlsplit

MAX_DOC = 512 * 1024
MAX_DOCS = 10000
MAX_TOTAL = 32 * 1024 * 1024
MAX_LINKS = 2000
INLINE = re.compile(r'(?<!!)\[[^\]\n]*\]\(\s*(<[^>\n]+>|[^\s)]+)(?:\s+["\'][^\n]*?["\'])?\s*\)')
REFERENCE = re.compile(r'^\s{0,3}\[([^\]]+)\]:\s*(<[^>]+>|\S+)')
REF_USE = re.compile(r'(?<!!)\[([^\]\n]+)\]\[([^\]\n]*)\]')
HEADING = re.compile(r'^\s{0,3}#{1,6}\s+(.+?)\s*#*\s*$')

def main():
    if os.environ.get('FOUNDATION_CANDIDATE') != '1':
        raise ValueError('run this checker through foundation.py with candidate scope')
    root = Path.cwd().resolve()
    files = sorted(p for p in root.rglob('*') if p.is_file() or p.is_symlink())
    docs = [p for p in files if p.suffix.lower() in ('.md', '.markdown')]
    if len(docs) > MAX_DOCS:
        raise ValueError('too many documents')
    total = 0
    contents = {}
    for path in docs:
        resolved = path.resolve(strict=True)
        if root not in resolved.parents or not resolved.is_file():
            raise ValueError(str(path.relative_to(root)) + ': unsafe document')
        data = resolved.read_bytes()
        total += len(data)
        if len(data) > MAX_DOC or total > MAX_TOTAL:
            raise ValueError('document byte limit exceeded')
        contents[path] = data.decode('utf-8')
    faults = []
    for required in ('AGENTS.md', 'docs/README.md'):
        if not (root / required).is_file():
            faults.append(required + ': required Foundation document is missing')
    anchors = {}
    for path, text in contents.items():
        seen = {}
        found = set()
        fence = None
        for line in text.splitlines():
            marker = re.match(r'^\s{0,3}(`{3,}|~{3,})', line)
            if marker:
                token = marker.group(1)
                if fence is None:
                    fence = token
                elif token[0] == fence[0] and len(token) >= len(fence):
                    fence = None
                continue
            if fence:
                continue
            match = HEADING.match(line)
            if match:
                title = match.group(1).strip()
                if not re.fullmatch(r'[A-Za-z0-9 _-]+', title):
                    continue
                slug = re.sub(r'\s+', '-', title.lower())
                count = seen.get(slug, 0)
                seen[slug] = count + 1
                found.add(slug if count == 0 else slug + '-' + str(count))
        anchors[path.resolve()] = found
    for path, text in contents.items():
        references = {}
        lines = text.splitlines()
        ref_fence = None
        for line in lines:
            marker = re.match(r'^\s{0,3}(`{3,}|~{3,})', line)
            if marker:
                token = marker.group(1)
                if ref_fence is None:
                    ref_fence = token
                elif token[0] == ref_fence[0] and len(token) >= len(ref_fence):
                    ref_fence = None
                continue
            if not ref_fence:
                ref = REFERENCE.match(line)
                if ref:
                    references[ref.group(1).casefold()] = ref.group(2)
        links = []
        fence = None
        for number, line in enumerate(lines, 1):
            marker = re.match(r'^\s{0,3}(`{3,}|~{3,})', line)
            if marker:
                token = marker.group(1)
                if fence is None:
                    fence = token
                elif token[0] == fence[0] and len(token) >= len(fence):
                    fence = None
                continue
            if fence:
                continue
            # Inline code is outside the supported link grammar.
            line = re.sub(r'`+[^`]*`+', '', line)
            links.extend((number, match.group(1)) for match in INLINE.finditer(line))
            for match in REF_USE.finditer(line):
                key = (match.group(2) or match.group(1)).casefold()
                if key in references:
                    links.append((number, references[key]))
        if len(links) > MAX_LINKS:
            raise ValueError(str(path.relative_to(root)) + ': link limit exceeded')
        for number, raw in links:
            if len(raw) > 2048:
                raise ValueError('link target exceeds limit')
            raw = raw.strip('<>')
            parsed = urlsplit(raw)
            if parsed.scheme or parsed.netloc or raw.startswith('//'):
                continue
            target_name = unquote(parsed.path)
            if '\x00' in target_name or '\\' in target_name:
                faults.append(f'{path.relative_to(root)}:{number}: unsafe link {raw}')
                continue
            target = (root / target_name.lstrip('/')) if target_name.startswith('/') else (path.parent / target_name if target_name else path)
            resolved = target.resolve()
            if root not in resolved.parents and resolved != root:
                faults.append(f'{path.relative_to(root)}:{number}: link escapes repository: {raw}')
            elif not resolved.is_file() and not resolved.is_dir():
                faults.append(f'{path.relative_to(root)}:{number}: missing target: {raw}')
            # Only report anchors where all headings have the simple grammar.
            elif parsed.fragment and resolved in anchors:
                target_text = contents.get(target)
                if target_text is None:
                    target_text = next((v for k, v in contents.items() if k.resolve() == resolved), '')
                headings = [HEADING.match(l) for l in target_text.splitlines()]
                has_setext_or_html = any(re.match(r'^\s{0,3}(?:={2,}|-{2,})\s*$', line) or '<' in line for line in target_text.splitlines())
                if not has_setext_or_html and all(not m or re.fullmatch(r'[A-Za-z0-9 _-]+', m.group(1).strip()) for m in headings):
                    if unquote(parsed.fragment) not in anchors[resolved]:
                        faults.append(f'{path.relative_to(root)}:{number}: missing anchor: {raw}')
    for fault in faults[:1000]:
        print(fault, file=sys.stderr)
    if len(faults) > 1000:
        print('additional findings omitted', file=sys.stderr)
    if faults:
        return 1
    print('Foundation docs: local Markdown links checked; semantic accuracy and unsupported Markdown are outside coverage.')
    return 0

if __name__ == '__main__':
    try:
        sys.exit(main())
    except (OSError, UnicodeError, ValueError) as exc:
        print('Foundation docs: ' + str(exc), file=sys.stderr)
        sys.exit(1)
