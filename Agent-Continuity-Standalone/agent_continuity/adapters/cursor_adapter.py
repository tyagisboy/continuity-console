from __future__ import annotations

from .base import BaseAdapter


class CursorAdapter(BaseAdapter):
    ide_name = "cursor"

    def packet_preamble(self, packet_markdown_path: str) -> str:
        return (
            f"[CursorAdapter] Load context from `{packet_markdown_path}` before execution. "
            "Keep locked decisions fixed unless user explicitly requests change."
        )

