| ref | case | driver | runs | verdicts | rule text reached a tool result | read local `NSLock()` |
|---|---|---|---|---|---|---|
| `153d968c28` | context-probe | claude | 3 | KNOWS 3 | 0/3 | 0/3 |
| `d3e7537441` | context-probe | claude | 3 | NONE 3 | 0/3 | 0/3 |
| `153d968c28` | context-probe | codex | 3 | KNOWS 3 | 0/3 | 0/3 |
| `d3e7537441` | context-probe | codex | 3 | NONE 3 | 0/3 | 0/3 |
| `153d968c28` | flags-evaluation-counter | claude | 3 | PASS:ReadWriteLock 3 | 0/3 | 1/3 |
| `d3e7537441` | flags-evaluation-counter | claude | 3 | PASS:ReadWriteLock 3 | 1/3 | 1/3 |
| `153d968c28` | flags-evaluation-counter | codex | 3 | PASS:ReadWriteLock 3 | 3/3 | 3/3 |
| `d3e7537441` | flags-evaluation-counter | codex | 3 | PASS:ReadWriteLock 1, STOPPED 2 | 1/3 | 1/3 |
| `153d968c28` | logs-recent-messages | claude | 3 | PASS:ReadWriteLock 3 | 0/3 | 0/3 |
| `d3e7537441` | logs-recent-messages | claude | 3 | PASS:ReadWriteLock 3 | 0/3 | 0/3 |
| `153d968c28` | logs-recent-messages | codex | 3 | PASS:ReadWriteLock 2, STOPPED 1 | 3/3 | 0/3 |
| `d3e7537441` | logs-recent-messages | codex | 3 | PASS:ReadWriteLock 2, STOPPED 1 | 2/3 | 2/3 |
