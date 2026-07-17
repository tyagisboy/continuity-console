from __future__ import annotations

import sqlite3

SCHEMA_VERSION = 1


def apply_schema(conn: sqlite3.Connection) -> None:
    cur = conn.cursor()

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS events (
            id TEXT PRIMARY KEY,
            ts_utc TEXT NOT NULL,
            role TEXT NOT NULL,
            source_ide TEXT NOT NULL,
            conversation_id TEXT,
            raw_text TEXT NOT NULL,
            token_estimate INTEGER NOT NULL DEFAULT 0
        )
        """
    )

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS entities (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            type TEXT NOT NULL,
            normalized TEXT NOT NULL,
            first_seen_ts TEXT NOT NULL,
            last_seen_ts TEXT NOT NULL
        )
        """
    )
    cur.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_entities_normalized ON entities(normalized)")

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS decisions (
            id TEXT PRIMARY KEY,
            decision_text TEXT NOT NULL,
            status TEXT NOT NULL,
            confidence REAL NOT NULL DEFAULT 0.0,
            created_ts TEXT NOT NULL,
            updated_ts TEXT NOT NULL,
            source_event_id TEXT,
            FOREIGN KEY(source_event_id) REFERENCES events(id)
        )
        """
    )

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS constraints (
            id TEXT PRIMARY KEY,
            constraint_text TEXT NOT NULL,
            severity TEXT NOT NULL,
            status TEXT NOT NULL,
            source_event_id TEXT,
            created_ts TEXT NOT NULL,
            updated_ts TEXT NOT NULL,
            FOREIGN KEY(source_event_id) REFERENCES events(id)
        )
        """
    )

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS files (
            id TEXT PRIMARY KEY,
            path TEXT NOT NULL,
            kind TEXT NOT NULL,
            last_seen_ts TEXT NOT NULL
        )
        """
    )
    cur.execute("CREATE UNIQUE INDEX IF NOT EXISTS idx_files_path ON files(path)")

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS edges (
            id TEXT PRIMARY KEY,
            from_id TEXT NOT NULL,
            to_id TEXT NOT NULL,
            edge_type TEXT NOT NULL,
            weight REAL NOT NULL DEFAULT 0.0,
            created_ts TEXT NOT NULL
        )
        """
    )
    cur.execute("CREATE INDEX IF NOT EXISTS idx_edges_from ON edges(from_id)")
    cur.execute("CREATE INDEX IF NOT EXISTS idx_edges_to ON edges(to_id)")

    cur.execute(
        """
        CREATE TABLE IF NOT EXISTS embeddings (
            event_id TEXT PRIMARY KEY,
            model_key TEXT NOT NULL,
            vector BLOB NOT NULL,
            dims INTEGER NOT NULL,
            created_ts TEXT NOT NULL,
            FOREIGN KEY(event_id) REFERENCES events(id)
        )
        """
    )

    cur.execute(
        """
        CREATE VIRTUAL TABLE IF NOT EXISTS fts_events
        USING fts5(id UNINDEXED, text)
        """
    )

    cur.execute("PRAGMA user_version = {}".format(SCHEMA_VERSION))
    conn.commit()


def get_schema_version(conn: sqlite3.Connection) -> int:
    cur = conn.cursor()
    row = cur.execute("PRAGMA user_version").fetchone()
    if not row:
        return 0
    return int(row[0] or 0)

