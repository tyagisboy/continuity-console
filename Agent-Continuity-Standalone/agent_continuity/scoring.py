from __future__ import annotations

import math
from dataclasses import dataclass
from datetime import datetime, timezone

from .config import ContinuityConfig


@dataclass
class CandidateFeatures:
    semantic: float = 0.0
    lexical: float = 0.0
    graph: float = 0.0
    recency: float = 0.0
    decision_boost: float = 0.0
    penalty_superseded: float = 0.0
    penalty_stale: float = 0.0


@dataclass
class ScoredCandidate:
    candidate_id: str
    candidate_type: str
    text: str
    ts_utc: str
    features: CandidateFeatures
    score: float


def normalize_bm25_rank(rank: float) -> float:
    # FTS5 bm25: lower is better. Transform to 0..1-ish.
    val = 1.0 / (1.0 + max(0.0, rank))
    return max(0.0, min(1.0, val))


def recency_score(ts_utc: str, half_life_days: float = 7.0) -> float:
    if not ts_utc:
        return 0.0
    try:
        ts = datetime.fromisoformat(ts_utc)
        if ts.tzinfo is None:
            ts = ts.replace(tzinfo=timezone.utc)
    except Exception:
        return 0.0

    age_seconds = (datetime.now(timezone.utc) - ts.astimezone(timezone.utc)).total_seconds()
    age_days = max(0.0, age_seconds / 86400.0)
    # Exponential decay with configurable half-life.
    return math.exp(-math.log(2) * (age_days / max(0.1, half_life_days)))


def stale_penalty(ts_utc: str, stale_days: int, stale_weight: float) -> float:
    if not ts_utc:
        return 0.0
    try:
        ts = datetime.fromisoformat(ts_utc)
        if ts.tzinfo is None:
            ts = ts.replace(tzinfo=timezone.utc)
    except Exception:
        return 0.0
    age_days = (datetime.now(timezone.utc) - ts.astimezone(timezone.utc)).total_seconds() / 86400.0
    if age_days <= stale_days:
        return 0.0
    # Grows slowly after threshold and capped.
    extra = min(1.0, (age_days - stale_days) / max(1.0, stale_days))
    return stale_weight * extra


def compute_score(features: CandidateFeatures, cfg: ContinuityConfig) -> float:
    base = (
        cfg.w_semantic * features.semantic
        + cfg.w_lexical * features.lexical
        + cfg.w_graph * features.graph
        + cfg.w_recency * features.recency
        + cfg.w_decision_boost * features.decision_boost
    )
    penalties = features.penalty_superseded + features.penalty_stale
    return base - penalties

