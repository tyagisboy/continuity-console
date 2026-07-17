from __future__ import annotations

from .base import BaseAdapter


class ClaudeCodeAdapter(BaseAdapter):
    ide_name = "claude_code"

    def packet_preamble(self, packet_markdown_path: str) -> str:
        return (
            f"[ClaudeCodeAdapter] Read `{packet_markdown_path}` first. "
            "Follow locked decisions and constraints unless user supersedes them."
        )

