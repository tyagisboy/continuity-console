from __future__ import annotations

import hashlib
import math
from typing import Iterable

from .config import ContinuityConfig


def cosine_similarity(a: Iterable[float], b: Iterable[float]) -> float:
    va = list(a)
    vb = list(b)
    if not va or not vb or len(va) != len(vb):
        return 0.0
    dot = sum(x * y for x, y in zip(va, vb))
    na = math.sqrt(sum(x * x for x in va))
    nb = math.sqrt(sum(y * y for y in vb))
    if na == 0 or nb == 0:
        return 0.0
    return max(-1.0, min(1.0, dot / (na * nb)))


def _normalize(vec: list[float]) -> list[float]:
    norm = math.sqrt(sum(v * v for v in vec))
    if norm == 0:
        return vec
    return [v / norm for v in vec]


def hash_embedding(text: str, dims: int = 128) -> list[float]:
    vec = [0.0] * dims
    tokens = [t for t in text.lower().split() if t]
    if not tokens:
        return vec
    for token in tokens:
        digest = hashlib.sha256(token.encode("utf-8")).digest()
        idx = int.from_bytes(digest[:4], "big") % dims
        sign = -1.0 if digest[4] % 2 else 1.0
        vec[idx] += sign
    return _normalize(vec)


def local_sentence_transformer_embedding(text: str, model_name: str) -> list[float] | None:
    try:
        from sentence_transformers import SentenceTransformer  # type: ignore
    except Exception:
        return None
    try:
        model = SentenceTransformer(model_name)
        vec = model.encode([text], normalize_embeddings=True)[0]
        return [float(x) for x in vec]
    except Exception:
        return None


def openai_embedding(text: str, model: str) -> list[float] | None:
    try:
        from openai import OpenAI  # type: ignore
    except Exception:
        return None
    try:
        client = OpenAI()
        response = client.embeddings.create(model=model, input=text)
        data = response.data[0].embedding
        return [float(x) for x in data]
    except Exception:
        return None


def embed_text(text: str, cfg: ContinuityConfig) -> tuple[str, list[float]]:
    mode = cfg.embedding_mode
    if mode in ("offline_local_model", "hybrid_offline_plus_api_fallback"):
        vec = local_sentence_transformer_embedding(text, cfg.local_model_name)
        if vec:
            return ("local_sentence_transformer:" + cfg.local_model_name, vec)

    if mode in ("provider_api", "hybrid_offline_plus_api_fallback"):
        vec = openai_embedding(text, cfg.api_model)
        if vec:
            return ("api_openai:" + cfg.api_model, vec)

    # Guaranteed fallback.
    return ("local_hash", hash_embedding(text, dims=cfg.vector_dims))

