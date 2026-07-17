from __future__ import annotations

import re
import uuid
from dataclasses import dataclass
from pathlib import Path

from .config import ContinuityConfig, load_config, save_default_config
from .embeddings import embed_text
from .packet import ContextPacket, build_context_packet, write_context_packet
from .retrieval import retrieve_candidates, select_diverse_top
from .store import MemoryStore

DECISION_PATTERN = re.compile(r"^(decision|resolution|final|locked)\b", re.IGNORECASE)
CONSTRAINT_PATTERN = re.compile(
    r"\b(must|should not|do not|never|required|constraint|non-negotiable)\b", re.IGNORECASE
)
FILE_PATTERN = re.compile(r"([A-Za-z]:\\[^\s]+|(?:\.{0,2}/)?[A-Za-z0-9_.\-/\\]+\.[A-Za-z0-9]+)")
ENTITY_PATTERN = re.compile(r"\b[A-Za-z][A-Za-z0-9_-]{2,}\b")


@dataclass
class CaptureResult:
    event_id: str
    decisions_added: int
    constraints_added: int
    entities_linked: int
    files_linked: int


class ContinuityEngine:
    def __init__(self, project_root: Path):
        self.project_root = project_root
        self.store = MemoryStore(project_root)
        self.config = load_config(project_root)

    def init(self, overwrite_config: bool = False) -> None:
        self.store.init()
        save_default_config(self.project_root, overwrite=overwrite_config)
        base = self.project_root / ".agent-continuity"
        base.mkdir(parents=True, exist_ok=True)
        packet_path = base / "current-context-packet.md"
        if not packet_path.exists():
            packet_path.write_text("# Context Packet\n\n- (empty)\n", encoding="utf-8")

    def _extract_decisions(self, text: str) -> list[str]:
        lines = [line.strip() for line in text.splitlines() if line.strip()]
        hits = []
        for line in lines:
            if DECISION_PATTERN.search(line):
                hits.append(line)
        return hits[:8]

    def _extract_constraints(self, text: str) -> list[str]:
        lines = [line.strip() for line in text.splitlines() if line.strip()]
        hits = []
        for line in lines:
            if CONSTRAINT_PATTERN.search(line):
                hits.append(line)
        return hits[:8]

    def _extract_files(self, text: str) -> list[str]:
        return list({m.group(1).strip() for m in FILE_PATTERN.finditer(text)})[:12]

    def _extract_entities(self, text: str) -> list[str]:
        raw = [m.group(0).strip() for m in ENTITY_PATTERN.finditer(text)]
        stop = {
            "the",
            "and",
            "for",
            "with",
            "this",
            "that",
            "from",
            "into",
            "your",
            "project",
            "agent",
            "continuity",
        }
        entities = [x for x in raw if x.lower() not in stop]
        seen = set()
        out = []
        for e in entities:
            key = e.lower()
            if key in seen:
                continue
            seen.add(key)
            out.append(e)
            if len(out) >= 30:
                break
        return out

    def capture_event(
        self,
        role: str,
        source_ide: str,
        text: str,
        conversation_id: str = "",
    ) -> CaptureResult:
        event = self.store.insert_event(role=role, source_ide=source_ide, text=text, conversation_id=conversation_id)

        model_key, vector = embed_text(text, self.config)
        self.store.upsert_embedding(event_id=event.id, model_key=model_key, vector=vector)

        decisions = self._extract_decisions(text)
        constraints = self._extract_constraints(text)
        files = self._extract_files(text)
        entities = self._extract_entities(text)

        decisions_added = 0
        for d in decisions:
            self.store.insert_decision(decision_text=d, source_event_id=event.id, status="locked", confidence=0.85)
            decisions_added += 1

        constraints_added = 0
        for c in constraints:
            self.store.insert_constraint(constraint_text=c, source_event_id=event.id, severity="medium", status="active")
            constraints_added += 1

        file_links = 0
        for f in files:
            fid = self.store.upsert_file(path=f, kind="referenced")
            self.store.insert_edge(from_id=event.id, to_id=fid, edge_type="mentions_file", weight=1.0)
            file_links += 1

        entity_links = 0
        for e in entities:
            eid = self.store.upsert_entity(name=e, entity_type="term")
            self.store.insert_edge(from_id=event.id, to_id=eid, edge_type="mentions_entity", weight=0.6)
            entity_links += 1

        return CaptureResult(
            event_id=event.id,
            decisions_added=decisions_added,
            constraints_added=constraints_added,
            entities_linked=entity_links,
            files_linked=file_links,
        )

    def build_packet(
        self,
        prompt: str,
        source_ide: str,
        budget: int | None = None,
    ) -> ContextPacket:
        cfg = self.config
        retrieval = retrieve_candidates(store=self.store, prompt=prompt, cfg=cfg)
        selected = select_diverse_top(retrieval.scored, budget_count=20)
        locked = [str(x["decision_text"]) for x in self.store.get_locked_decisions(limit=12)]
        constraints = [str(x["constraint_text"]) for x in self.store.get_active_constraints(limit=12)]
        packet = build_context_packet(
            prompt=prompt,
            locked_decisions=locked,
            constraints=constraints,
            candidates=selected,
            token_budget=budget or cfg.token_budget_default,
        )
        packet_path = self.project_root / ".agent-continuity" / "current-context-packet.md"
        write_context_packet(packet, packet_path)
        return packet

    def status(self) -> dict:
        base = self.store.status()
        base["latest_locked_decisions"] = [
            str(item["decision_text"]) for item in self.store.get_locked_decisions(limit=5)
        ]
        packet_path = self.project_root / ".agent-continuity" / "current-context-packet.md"
        base["packet_path"] = str(packet_path)
        base["packet_exists"] = packet_path.exists()
        return base

