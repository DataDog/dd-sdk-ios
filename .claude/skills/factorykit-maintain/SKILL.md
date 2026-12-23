---
name: factorykit-maintain
description: Add, change, or remove repository-local Foundation checks and advisory nudges in factoryspec.json. Use for maintaining an adopted Foundation, not initial onboarding.
---

# Maintain FactoryKit Foundation

Work from this repository's root. Read its applicable agent instructions,
`factoryspec.json`, `scripts/foundation.py`, and relevant check scripts before
changing them. Git and Python 3.9 or newer are required; Foundation needs no
installed FactoryKit package, MCP server, or third-party Python dependency.
Preserve unrelated checks, guidance, staged work, and existing hook integrations.

Edit `factoryspec.json` and local scripts to add, modify, or remove the requested
checks or nudges. Its only top-level sections are `checks` and `nudges`. Checks
have `id`, `description`, `command` (an argv array), `events` and `scope`
(`candidate` or `worktree`). Nudges have `id`, `events`, and exactly one of
`message` or `command`. Events are `manual`, `pre-commit`, and `pre-push`;
`{python}` as the first command argument selects the running Python. Candidate commands
run against a materialized selected Git snapshot and receive `FOUNDATION_EVENT`
and `FOUNDATION_SNAPSHOT`; worktree commands run in the actual checkout. Choose
scope and events deliberately; nudges are advisory and checks enforce failure.
Do not require shell parsing for argv or depend on files outside this repository.

Run from the repository root:

```sh
python3 scripts/foundation.py validate
python3 scripts/foundation.py generate
python3 scripts/foundation.py generate --check
python3 scripts/foundation.py run --event manual
```

Manual candidate checks see tracked worktree files including unstaged edits, but
not untracked files. Stage only exact newly created paths needed for verification,
preserving unrelated staged work. Pre-commit uses the index; pre-push checks each
non-deletion pushed source commit. Check expected failures and successes for the
changed behavior, and report actual results and any unmet command prerequisites.
`generate` updates tracked `.githooks` but does not activate them. Preserve the
existing hook manager; only install or remove the local hook path if authorized:
`python3 scripts/foundation.py install-hooks` or `python3 scripts/foundation.py
install-hooks --remove`. Changes remain entirely repository-local.
