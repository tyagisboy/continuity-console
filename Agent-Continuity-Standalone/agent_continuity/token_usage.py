from __future__ import annotations

import json
import re
from dataclasses import dataclass
from typing import Any

INPUT_FIELDS = (
    "input_tokens",
    "inputTokens",
    "prompt_tokens",
    "promptTokens",
    "prompt_eval_count",
    "prompt_eval_tokens",
)
OUTPUT_FIELDS = (
    "output_tokens",
    "outputTokens",
    "completion_tokens",
    "completionTokens",
    "eval_count",
    "completion_eval_count",
    "generated_tokens",
    "generatedTokens",
)
CACHE_READ_FIELDS = (
    "cache_read_tokens",
    "cacheReadTokens",
    "cached_tokens",
    "cachedTokens",
    "cache_read_input_tokens",
    "cacheReadInputTokens",
)
CACHE_WRITE_FIELDS = (
    "cache_write_tokens",
    "cacheWriteTokens",
    "cache_creation_input_tokens",
    "cacheCreationInputTokens",
    "cache_write_input_tokens",
)
TOTAL_FIELDS = ("total_tokens", "totalTokens", "token_count", "tokenCount")
NESTED_CONTAINERS = (
    "usage",
    "token_usage",
    "tokens",
    "tokenUsage",
    "metadata",
    "stats",
    "metrics",
    "llm",
    "response",
    "result",
    "data",
)
RUNTIME_FIELDS = (
    "source_ide",
    "sourceIde",
    "ide",
    "client",
    "tool",
    "provider",
    "platform",
    "agent",
    "runtime",
)


@dataclass
class TokenUsage:
    input_tokens: int = 0
    output_tokens: int = 0
    cache_read_tokens: int = 0
    cache_write_tokens: int = 0
    total_tokens: int = 0
    token_source: str = "none"
    runtime: str = "unknown"


def estimate_tokens_from_text(text: str) -> int:
    if not text or not text.strip():
        return 0
    return max(1, int(len(text) / 4))


def _to_int(value: Any) -> int | None:
    if value is None:
        return None
    if isinstance(value, bool):
        return None
    if isinstance(value, (int, float)):
        return max(0, int(value))
    if isinstance(value, str) and value.strip().isdigit():
        return int(value.strip())
    return None


def _resolve_numeric(value: Any, field_names: tuple[str, ...], depth: int = 0) -> int | None:
    if depth > 6 or value is None:
        return None

    if isinstance(value, dict):
        for name in field_names:
            if name in value:
                found = _resolve_numeric(value[name], field_names, depth + 1)
                if found is not None:
                    return found
        for name in field_names:
            for key, child in value.items():
                if key == name:
                    continue
                if isinstance(child, (dict, list)):
                    found = _resolve_numeric(child, field_names, depth + 1)
                    if found is not None:
                        return found
        if depth < 6:
            for container in NESTED_CONTAINERS:
                if container in value:
                    found = _resolve_numeric(value[container], field_names, depth + 1)
                    if found is not None:
                        return found
        return None

    if isinstance(value, list):
        for item in value:
            found = _resolve_numeric(item, field_names, depth + 1)
            if found is not None:
                return found
        return None

    return _to_int(value)


def _regex_int(raw: str, pattern: str) -> int | None:
    match = re.search(pattern, raw, re.IGNORECASE)
    if not match:
        return None
    return _to_int(match.group(1))


def runtime_label_from_payload(payload: dict[str, Any], raw_fallback: str = "", source: str = "") -> str:
    labels: list[str] = []
    for name in RUNTIME_FIELDS:
        value = payload.get(name)
        if value and str(value).strip():
            labels.append(str(value).strip().lower())

    raw = raw_fallback or ""
    if raw:
        for pattern, label in (
            (r'"cursor_version"\s*:\s*"[^"]+"', "cursor"),
            (r'"source_ide"\s*:\s*"(?P<v>[^"]+)"', None),
            (r'"provider"\s*:\s*"(?P<v>[^"]+)"', None),
            (r'"model_provider"\s*:\s*"(?P<v>[^"]+)"', None),
        ):
            match = re.search(pattern, raw, re.IGNORECASE)
            if match:
                labels.append(label or match.group("v").strip().lower())
        for hint in ("ollama", "lmstudio", "openai", "anthropic", "codex", "claude"):
            if re.search(rf"\b{hint}\b", raw, re.IGNORECASE):
                labels.append(hint)

    if source.strip():
        labels.append(source.strip().lower())

    unique: list[str] = []
    for label in labels:
        if label and label not in unique:
            unique.append(label)
    if not unique:
        return "unknown"
    return "/".join(unique[:2])


def extract_token_usage(
    payload: dict[str, Any] | None,
    *,
    raw_fallback: str = "",
    role: str = "",
    text: str = "",
    source: str = "",
) -> TokenUsage:
    payload = payload or {}
    raw = raw_fallback or ""

    input_tokens = _resolve_numeric(payload, INPUT_FIELDS) or 0
    output_tokens = _resolve_numeric(payload, OUTPUT_FIELDS) or 0
    cache_read_tokens = _resolve_numeric(payload, CACHE_READ_FIELDS) or 0
    cache_write_tokens = _resolve_numeric(payload, CACHE_WRITE_FIELDS) or 0
    total_tokens = _resolve_numeric(payload, TOTAL_FIELDS) or 0

    if raw:
        if input_tokens == 0:
            input_tokens = _regex_int(raw, r'"(?:input_tokens|inputTokens|prompt_tokens|promptTokens)"\s*:\s*(\d+)') or 0
        if output_tokens == 0:
            output_tokens = (
                _regex_int(raw, r'"(?:output_tokens|outputTokens|completion_tokens|completionTokens|eval_count)"\s*:\s*(\d+)')
                or 0
            )
        if cache_read_tokens == 0:
            cache_read_tokens = (
                _regex_int(raw, r'"(?:cache_read_tokens|cacheReadTokens|cache_read_input_tokens)"\s*:\s*(\d+)') or 0
            )
        if cache_write_tokens == 0:
            cache_write_tokens = (
                _regex_int(raw, r'"(?:cache_write_tokens|cacheWriteTokens|cache_creation_input_tokens)"\s*:\s*(\d+)')
                or 0
            )
        if total_tokens == 0:
            total_tokens = _regex_int(raw, r'"(?:total_tokens|totalTokens)"\s*:\s*(\d+)') or 0

    has_reported = any(
        x > 0 for x in (input_tokens, output_tokens, cache_read_tokens, cache_write_tokens, total_tokens)
    )
    token_source = "none"
    if has_reported:
        token_source = "reported"
    elif text.strip():
        estimated = estimate_tokens_from_text(text)
        if estimated > 0:
            if role.strip().lower() == "assistant":
                output_tokens = estimated
            else:
                input_tokens = estimated
            token_source = "estimated"
            has_reported = True

    if total_tokens <= 0:
        total_tokens = input_tokens + output_tokens

    return TokenUsage(
        input_tokens=input_tokens,
        output_tokens=output_tokens,
        cache_read_tokens=cache_read_tokens,
        cache_write_tokens=cache_write_tokens,
        total_tokens=total_tokens,
        token_source=token_source,
        runtime=runtime_label_from_payload(payload, raw_fallback=raw, source=source),
    )


def extract_token_usage_from_json(
    raw_json: str,
    *,
    role: str = "",
    text: str = "",
    source: str = "",
) -> TokenUsage:
    try:
        payload = json.loads(raw_json or "{}")
    except Exception:
        payload = {}
    if not isinstance(payload, dict):
        payload = {}
    return extract_token_usage(payload, raw_fallback=raw_json, role=role, text=text, source=source)
