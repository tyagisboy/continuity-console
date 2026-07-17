from __future__ import annotations

import json
from dataclasses import dataclass

from ..token_usage import TokenUsage, extract_token_usage_from_json


@dataclass
class AdapterPayload:
    role: str
    text: str
    conversation_id: str = ""
    token_usage: TokenUsage | None = None


class BaseAdapter:
    ide_name: str = "generic"

    def parse_payload(self, raw_json: str) -> AdapterPayload:
        try:
            payload = json.loads(raw_json or "{}")
        except Exception:
            payload = {}
        if not isinstance(payload, dict):
            payload = {}
        role = self._get_role(payload)
        text = self._extract_text(payload)
        conv = str(payload.get("conversation_id") or payload.get("thread_id") or "")
        token_usage = extract_token_usage_from_json(
            raw_json,
            role=role,
            text=text,
            source=self.ide_name,
        )
        return AdapterPayload(role=role, text=text, conversation_id=conv, token_usage=token_usage)

    def extract_token_usage(self, raw_json: str, *, role: str = "", text: str = "") -> TokenUsage:
        return extract_token_usage_from_json(
            raw_json,
            role=role or "user",
            text=text,
            source=self.ide_name,
        )

    def _get_role(self, payload: dict) -> str:
        role = str(payload.get("role") or "").strip().lower()
        if role in ("user", "assistant", "system"):
            return role
        return "user"

    def _extract_text(self, payload: dict) -> str:
        for key in ("prompt", "text", "input", "message", "content"):
            value = payload.get(key)
            if value and isinstance(value, str):
                return value.strip()
        return ""

    def packet_preamble(self, packet_markdown_path: str) -> str:
        return (
            "Use continuity packet from: "
            f"{packet_markdown_path}. Treat locked decisions as immutable unless user asks to override."
        )

