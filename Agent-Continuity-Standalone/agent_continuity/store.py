from __future__ import annotations

import json
import sqlite3
import uuid
from dataclasses import dataclass
from datetime import datetime, timezone
from pathlib import Path
from typing import Iterable

from .schema import apply_schema


def now_iso() -> str:
    return datetime.now(timezone.utc).isoformat()


def estimate_tokens(text: str) -> int:
    # Lightweight estimation suitable for budgeting.
    words = max(1, len(text.split()))
    return int(words * 1.3)


def normalize_term(value: str) -> str:
    return " ".join(value.lower().strip().split())


def serialize_vector(vector: list[float]) -> bytes:
    return json.dumps(vector).encode("utf-8")


def deserialize_vector(blob: bytes) -> list[float]:
    if isinstance(blob, str):
        raw = blob
    else:
        raw = blob.decode("utf-8")
    return list(json.loads(raw))


@dataclass
class EventRecord:
    id: str
    ts_utc: str
    role: str
    source_ide: str
    conversation_id: str
    raw_text: str
    token_estimate: int


class MemoryStore:
    def __init__(self, project_root: Path):
        self.project_root = project_root
        self.base_dir = project_root / ".agent-continuity"
        self.db_path = self.base_dir / "memory.db"

    def connect(self) -> sqlite3.Connection:
        self.base_dir.mkdir(parents=True, exist_ok=True)
        conn = sqlite3.connect(self.db_path)
        conn.row_factory = sqlite3.Row
        conn.execute("PRAGMA foreign_keys=ON")
        return conn

    def init(self) -> None:
        with self.connect() as conn:
            apply_schema(conn)

    def insert_event(self, role: str, source_ide: str, text: str, conversation_id: str = "") -> EventRecord:
        record = EventRecord(
            id=str(uuid.uuid4()),
            ts_utc=now_iso(),
            role=role,
            source_ide=source_ide,
            conversation_id=conversation_id or "",
            raw_text=text,
            token_estimate=estimate_tokens(text),
        )
        with self.connect() as conn:
            conn.execute(
                """
                INSERT INTO events(id, ts_utc, role, source_ide, conversation_id, raw_text, token_estimate)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (
                    record.id,
                    record.ts_utc,
                    record.role,
                    record.source_ide,
                    record.conversation_id,
                    record.raw_text,
                    record.token_estimate,
                ),
            )
            conn.execute(
                "INSERT INTO fts_events(id, text) VALUES (?, ?)",
                (record.id, record.raw_text),
            )
            conn.commit()
        return record

    def upsert_embedding(self, event_id: str, model_key: str, vector: list[float]) -> None:
        payload = serialize_vector(vector)
        with self.connect() as conn:
            conn.execute(
                """
                INSERT INTO embeddings(event_id, model_key, vector, dims, created_ts)
                VALUES (?, ?, ?, ?, ?)
                ON CONFLICT(event_id) DO UPDATE SET
                  model_key=excluded.model_key,
                  vector=excluded.vector,
                  dims=excluded.dims,
                  created_ts=excluded.created_ts
                """,
                (event_id, model_key, payload, len(vector), now_iso()),
            )
            conn.commit()

    def upsert_entity(self, name: str, entity_type: str) -> str:
        normalized = normalize_term(name)
        with self.connect() as conn:
            row = conn.execute(
                "SELECT id FROM entities WHERE normalized = ?",
                (normalized,),
            ).fetchone()
            if row:
                entity_id = row["id"]
                conn.execute(
                    "UPDATE entities SET last_seen_ts = ?, name = ? WHERE id = ?",
                    (now_iso(), name, entity_id),
                )
            else:
                entity_id = str(uuid.uuid4())
                conn.execute(
                    """
                    INSERT INTO entities(id, name, type, normalized, first_seen_ts, last_seen_ts)
                    VALUES (?, ?, ?, ?, ?, ?)
                    """,
                    (entity_id, name, entity_type, normalized, now_iso(), now_iso()),
                )
            conn.commit()
            return entity_id

    def upsert_file(self, path: str, kind: str) -> str:
        with self.connect() as conn:
            row = conn.execute("SELECT id FROM files WHERE path = ?", (path,)).fetchone()
            if row:
                file_id = row["id"]
                conn.execute(
                    "UPDATE files SET kind = ?, last_seen_ts = ? WHERE id = ?",
                    (kind, now_iso(), file_id),
                )
            else:
                file_id = str(uuid.uuid4())
                conn.execute(
                    "INSERT INTO files(id, path, kind, last_seen_ts) VALUES (?, ?, ?, ?)",
                    (file_id, path, kind, now_iso()),
                )
            conn.commit()
            return file_id

    def insert_decision(
        self,
        decision_text: str,
        source_event_id: str,
        status: str = "locked",
        confidence: float = 0.9,
    ) -> str:
        decision_id = str(uuid.uuid4())
        ts = now_iso()
        with self.connect() as conn:
            conn.execute(
                """
                INSERT INTO decisions(id, decision_text, status, confidence, created_ts, updated_ts, source_event_id)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (decision_id, decision_text, status, confidence, ts, ts, source_event_id),
            )
            conn.commit()
        return decision_id

    def insert_constraint(
        self,
        constraint_text: str,
        source_event_id: str,
        severity: str = "medium",
        status: str = "active",
    ) -> str:
        constraint_id = str(uuid.uuid4())
        ts = now_iso()
        with self.connect() as conn:
            conn.execute(
                """
                INSERT INTO constraints(id, constraint_text, severity, status, source_event_id, created_ts, updated_ts)
                VALUES (?, ?, ?, ?, ?, ?, ?)
                """,
                (constraint_id, constraint_text, severity, status, source_event_id, ts, ts),
            )
            conn.commit()
        return constraint_id

    def insert_edge(self, from_id: str, to_id: str, edge_type: str, weight: float = 1.0) -> str:
        edge_id = str(uuid.uuid4())
        with self.connect() as conn:
            conn.execute(
                """
                INSERT INTO edges(id, from_id, to_id, edge_type, weight, created_ts)
                VALUES (?, ?, ?, ?, ?, ?)
                """,
                (edge_id, from_id, to_id, edge_type, weight, now_iso()),
            )
            conn.commit()
        return edge_id

    def search_lexical(self, query: str, limit: int = 20) -> list[sqlite3.Row]:
        safe_query = query.replace('"', " ")
        with self.connect() as conn:
            rows = conn.execute(
                """
                SELECT e.id, e.ts_utc, e.role, e.source_ide, e.raw_text, bm25(fts_events) AS rank
                FROM fts_events
                JOIN events e ON e.id = fts_events.id
                WHERE fts_events MATCH ?
                ORDER BY rank
                LIMIT ?
                """,
                (safe_query, limit),
            ).fetchall()
        return rows

    def get_recent_events(self, limit: int = 20) -> list[sqlite3.Row]:
        with self.connect() as conn:
            rows = conn.execute(
                """
                SELECT id, ts_utc, role, source_ide, raw_text, token_estimate
                FROM events
                ORDER BY ts_utc DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
        return rows

    def get_event_by_ids(self, event_ids: Iterable[str]) -> list[sqlite3.Row]:
        ids = [eid for eid in event_ids if eid]
        if not ids:
            return []
        placeholders = ",".join("?" for _ in ids)
        with self.connect() as conn:
            rows = conn.execute(
                f"""
                SELECT id, ts_utc, role, source_ide, raw_text, token_estimate
                FROM events
                WHERE id IN ({placeholders})
                """,
                tuple(ids),
            ).fetchall()
        return rows

    def get_embeddings(self) -> list[sqlite3.Row]:
        with self.connect() as conn:
            return conn.execute(
                "SELECT event_id, model_key, vector, dims, created_ts FROM embeddings"
            ).fetchall()

    def get_locked_decisions(self, limit: int = 20) -> list[sqlite3.Row]:
        with self.connect() as conn:
            rows = conn.execute(
                """
                SELECT id, decision_text, status, confidence, created_ts, updated_ts, source_event_id
                FROM decisions
                WHERE status = 'locked'
                ORDER BY updated_ts DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
        return rows

    def get_active_constraints(self, limit: int = 20) -> list[sqlite3.Row]:
        with self.connect() as conn:
            rows = conn.execute(
                """
                SELECT id, constraint_text, severity, status, source_event_id, updated_ts
                FROM constraints
                WHERE status = 'active'
                ORDER BY updated_ts DESC
                LIMIT ?
                """,
                (limit,),
            ).fetchall()
        return rows

    def get_edge_weights_for_targets(self, to_ids: Iterable[str]) -> dict[str, float]:
        ids = [x for x in to_ids if x]
        if not ids:
            return {}
        placeholders = ",".join("?" for _ in ids)
        with self.connect() as conn:
            rows = conn.execute(
                f"""
                SELECT to_id, SUM(weight) AS w
                FROM edges
                WHERE to_id IN ({placeholders})
                GROUP BY to_id
                """,
                tuple(ids),
            ).fetchall()
        return {row["to_id"]: float(row["w"] or 0.0) for row in rows}

    def status(self) -> dict:
        with self.connect() as conn:
            counts = {}
            for table in ["events", "entities", "decisions", "constraints", "files", "edges", "embeddings"]:
                row = conn.execute(f"SELECT COUNT(*) AS c FROM {table}").fetchone()
                counts[table] = int(row["c"])
            last_event = conn.execute(
                "SELECT ts_utc, source_ide FROM events ORDER BY ts_utc DESC LIMIT 1"
            ).fetchone()
        return {
            "db_path": str(self.db_path),
            "counts": counts,
            "last_event_ts": last_event["ts_utc"] if last_event else "",
            "last_event_source": last_event["source_ide"] if last_event else "",
        }

