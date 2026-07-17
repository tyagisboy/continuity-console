from __future__ import annotations

import json
import os
from dataclasses import asdict, dataclass
from pathlib import Path


DEFAULT_CONFIG_RELATIVE_PATH = ".agent-continuity/config.json"


@dataclass
class ContinuityConfig:
    embedding_mode: str = "hybrid_offline_plus_api_fallback"
    local_model_name: str = "all-MiniLM-L6-v2"
    api_provider: str = "openai"
    api_model: str = "text-embedding-3-small"
    vector_dims: int = 128
    token_budget_default: int = 900
    retrieval_top_k: int = 40
    stale_minutes_threshold: int = 30
    stale_turns_threshold: int = 8

    # Scoring weights
    w_semantic: float = 0.35
    w_lexical: float = 0.25
    w_graph: float = 0.20
    w_recency: float = 0.10
    w_decision_boost: float = 0.10

    # Penalty controls
    penalty_superseded: float = 0.20
    penalty_stale_days: int = 14
    penalty_stale_weight: float = 0.10

    @classmethod
    def from_dict(cls, payload: dict) -> "ContinuityConfig":
        fields = {k: v for k, v in payload.items() if k in cls.__dataclass_fields__}
        return cls(**fields)

    def to_dict(self) -> dict:
        return asdict(self)


def get_config_path(project_root: Path) -> Path:
    return project_root / DEFAULT_CONFIG_RELATIVE_PATH


def load_config(project_root: Path) -> ContinuityConfig:
    path = get_config_path(project_root)
    if not path.exists():
        return ContinuityConfig()
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        cfg = ContinuityConfig.from_dict(data)
    except Exception:
        cfg = ContinuityConfig()

    # Environment override for API keys provider side.
    mode_override = os.environ.get("AGENT_CONTINUITY_EMBEDDING_MODE", "").strip()
    if mode_override:
        cfg.embedding_mode = mode_override
    return cfg


def save_default_config(project_root: Path, overwrite: bool = False) -> Path:
    path = get_config_path(project_root)
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() and not overwrite:
        return path
    cfg = ContinuityConfig()
    path.write_text(json.dumps(cfg.to_dict(), indent=2), encoding="utf-8")
    return path

