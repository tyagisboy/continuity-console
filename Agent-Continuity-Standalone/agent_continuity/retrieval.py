from __future__ import annotations

from collections import defaultdict
from dataclasses import dataclass
from typing import Iterable

from .config import ContinuityConfig
from .embeddings import cosine_similarity, embed_text
from .scoring import (
    CandidateFeatures,
    ScoredCandidate,
    compute_score,
    normalize_bm25_rank,
    recency_score,
    stale_penalty,
)
from .store import MemoryStore, deserialize_vector


@dataclass
class RetrievalResult:
    scored: list[ScoredCandidate]
    query_vector_model: str


def classify_text_type(text: str) -> str:
    t = text.lower()
    if t.startswith("decision:") or "locked decision" in t:
        return "decision"
    if "must" in t or "do not" in t or "should not" in t:
        return "constraint"
    if "todo" in t or "next step" in t or "pending" in t:
        return "task"
    if "/" in text or "\\" in text or ".md" in t or ".py" in t or ".html" in t:
        return "file"
    return "recent_turn"


def _tokenize_query(prompt: str) -> str:
    cleaned = " ".join(prompt.strip().split())
    # Keep FTS query simple and resilient.
    return cleaned.replace('"', " ")


def retrieve_candidates(
    store: MemoryStore,
    prompt: str,
    cfg: ContinuityConfig,
    limit: int | None = None,
) -> RetrievalResult:
    query = _tokenize_query(prompt)
    top_k = limit or cfg.retrieval_top_k

    lexical_rows = store.search_lexical(query=query, limit=top_k)
    lexical_map: dict[str, float] = {}
    for row in lexical_rows:
        lexical_map[row["id"]] = normalize_bm25_rank(float(row["rank"]))

    query_model, query_vec = embed_text(prompt, cfg)
    embedding_rows = store.get_embeddings()
    semantic_map: dict[str, float] = {}
    for row in embedding_rows:
        event_id = row["event_id"]
        try:
            vec = deserialize_vector(row["vector"])
        except Exception:
            continue
        sim = cosine_similarity(query_vec, vec)
        semantic_map[event_id] = max(0.0, sim)

    recent_rows = store.get_recent_events(limit=max(20, top_k))
    candidate_ids = set(lexical_map.keys()) | set(semantic_map.keys()) | {r["id"] for r in recent_rows}

    # Candidate text rows.
    rows = store.get_event_by_ids(candidate_ids)
    row_by_id = {r["id"]: r for r in rows}

    # Graph feature from edge weights pointing to event IDs.
    graph_weights = store.get_edge_weights_for_targets(candidate_ids)
    max_graph_weight = max(graph_weights.values()) if graph_weights else 0.0

    # Decision boost from locked decision source-event linkage.
    locked_decisions = store.get_locked_decisions(limit=100)
    decision_event_ids = {d["source_event_id"] for d in locked_decisions if d["source_event_id"]}

    scored: list[ScoredCandidate] = []
    for event_id in candidate_ids:
        row = row_by_id.get(event_id)
        if row is None:
            continue
        text = str(row["raw_text"])
        ts_utc = str(row["ts_utc"])
        ctype = classify_text_type(text)

        features = CandidateFeatures(
            semantic=float(semantic_map.get(event_id, 0.0)),
            lexical=float(lexical_map.get(event_id, 0.0)),
            graph=float(graph_weights.get(event_id, 0.0) / max_graph_weight) if max_graph_weight > 0 else 0.0,
            recency=recency_score(ts_utc),
            decision_boost=1.0 if event_id in decision_event_ids else 0.0,
            penalty_superseded=0.0,
            penalty_stale=stale_penalty(
                ts_utc=ts_utc,
                stale_days=cfg.penalty_stale_days,
                stale_weight=cfg.penalty_stale_weight,
            ),
        )
        score = compute_score(features, cfg)
        scored.append(
            ScoredCandidate(
                candidate_id=event_id,
                candidate_type=ctype,
                text=text,
                ts_utc=ts_utc,
                features=features,
                score=score,
            )
        )

    scored.sort(key=lambda x: x.score, reverse=True)
    return RetrievalResult(scored=scored[: top_k * 2], query_vector_model=query_model)


def select_diverse_top(scored: Iterable[ScoredCandidate], budget_count: int = 16) -> list[ScoredCandidate]:
    pool = list(scored)
    if not pool:
        return []

    by_type: dict[str, list[ScoredCandidate]] = defaultdict(list)
    for item in pool:
        by_type[item.candidate_type].append(item)

    selected: list[ScoredCandidate] = []
    preferred_order = ["decision", "constraint", "task", "file", "recent_turn"]
    for t in preferred_order:
        items = by_type.get(t, [])
        if items:
            selected.append(items[0])
            if len(selected) >= budget_count:
                return selected

    selected_ids = {s.candidate_id for s in selected}
    for item in pool:
        if item.candidate_id in selected_ids:
            continue
        selected.append(item)
        selected_ids.add(item.candidate_id)
        if len(selected) >= budget_count:
            break
    return selected

