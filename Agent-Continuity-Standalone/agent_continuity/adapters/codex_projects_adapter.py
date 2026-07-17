from __future__ import annotations

from .base import BaseAdapter


class CodexProjectsAdapter(BaseAdapter):
    ide_name = "codex_projects"

    def packet_preamble(self, packet_markdown_path: str) -> str:
        return (
            f"[CodexProjectsAdapter] Apply continuity packet `{packet_markdown_path}` to the next run. "
            "Treat locked decisions as source of truth."
        )

