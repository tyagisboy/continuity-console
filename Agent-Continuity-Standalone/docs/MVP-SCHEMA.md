# MVP Schema and Migration Strategy

## Storage Location

- Primary DB: `.agent-continuity/memory.db`
- Primary packet output: `.agent-continuity/current-context-packet.md`
- Config: `.agent-continuity/config.json`

## Schema (SQLite)

### `events`
- `id TEXT PRIMARY KEY`
- `ts_utc TEXT`
- `role TEXT`
- `source_ide TEXT`
- `conversation_id TEXT`
- `raw_text TEXT`
- `token_estimate INT`

### `entities`
- `id TEXT PRIMARY KEY`
- `name TEXT`
- `type TEXT`
- `normalized TEXT` (unique index)
- `first_seen_ts TEXT`
- `last_seen_ts TEXT`

### `decisions`
- `id TEXT PRIMARY KEY`
- `decision_text TEXT`
- `status TEXT` (`locked|active|superseded`)
- `confidence REAL`
- `created_ts TEXT`
- `updated_ts TEXT`
- `source_event_id TEXT` (FK to `events`)

### `constraints`
- `id TEXT PRIMARY KEY`
- `constraint_text TEXT`
- `severity TEXT`
- `status TEXT`
- `source_event_id TEXT` (FK to `events`)
- `created_ts TEXT`
- `updated_ts TEXT`

### `files`
- `id TEXT PRIMARY KEY`
- `path TEXT` (unique index)
- `kind TEXT`
- `last_seen_ts TEXT`

### `edges`
- `id TEXT PRIMARY KEY`
- `from_id TEXT`
- `to_id TEXT`
- `edge_type TEXT`
- `weight REAL`
- `created_ts TEXT`

### `embeddings`
- `event_id TEXT PRIMARY KEY` (FK to `events`)
- `model_key TEXT`
- `vector BLOB`
- `dims INT`
- `created_ts TEXT`

### `fts_events`
- FTS5 virtual table over event text:
  - `id`
  - `text`

## Migration Strategy (MVP)

MVP uses `PRAGMA user_version` for schema versioning:

- Current version: `1`
- On init:
  1. Open DB
  2. Run idempotent `CREATE TABLE IF NOT EXISTS`
  3. Set `PRAGMA user_version = 1`

Future migration contract:

- Add `agent_continuity/migrations/` with one script per version bump.
- Read current version with `PRAGMA user_version`.
- Apply migrations in ascending order.
- Update `user_version` only after successful migration transaction.

## Why this design

- Fast cold-start and local-first operation.
- Works offline with deterministic hash embeddings fallback.
- Supports both lexical lookup and semantic retrieval without external infrastructure.

