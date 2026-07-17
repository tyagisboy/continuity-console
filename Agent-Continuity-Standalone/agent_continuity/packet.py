from __future__ import annotations

from dataclasses import dataclass
from pathlib import Path

from .scoring import ScoredCandidate


def estimate_tokens(text: str) -> int:
    return max(1, int(len(text.split()) * 1.3))


@dataclass
class ContextPacket:
    markdown: str
    token_estimate: int


def _clip(text: str, max_chars: int = 240) -> str:
    one_line = " ".join(text.split())
    if len(one_line) <= max_chars:
        return one_line
    return one_line[:max_chars].rstrip() + "..."


def build_context_packet(
    prompt: str,
    locked_decisions: list[str],
    constraints: list[str],
    candidates: list[ScoredCandidate],
    token_budget: int = 900,
) -> ContextPacket:
    lines: list[str] = []
    lines.append("# Context Packet")
    lines.append("")
    lines.append("## Prompt Focus")
    lines.append(f"- {_clip(prompt, 300)}")
    lines.append("")

    lines.append("## Locked Decisions")
    if locked_decisions:
        for d in locked_decisions[:10]:
            lines.append(f"- {_clip(d, 260)}")
    else:
        lines.append("- (none)")
    lines.append("")

    lines.append("## Active Constraints")
    if constraints:
        for c in constraints[:10]:
            lines.append(f"- {_clip(c, 260)}")
    else:
        lines.append("- (none)")
    lines.append("")

    lines.append("## Retrieved Context")
    if candidates:
        for c in candidates:
            lines.append(f"- [{c.candidate_type}] {_clip(c.text, 260)}")
    else:
        lines.append("- (none)")

    md = "\n".join(lines).strip() + "\n"
    token_est = estimate_tokens(md)
    if token_est <= token_budget:
        return ContextPacket(markdown=md, token_estimate=token_est)

    # Trim retrieved section progressively to respect budget.
    keep = len(candidates)
    while keep > 0:
        trimmed_lines = lines[:]
        idx = trimmed_lines.index("## Retrieved Context")
        trimmed_lines = trimmed_lines[: idx + 1]
        for c in candidates[:keep]:
            trimmed_lines.append(f"- [{c.candidate_type}] {_clip(c.text, 220)}")
        candidate_md = "\n".join(trimmed_lines).strip() + "\n"
        candidate_tokens = estimate_tokens(candidate_md)
        if candidate_tokens <= token_budget:
            return ContextPacket(markdown=candidate_md, token_estimate=candidate_tokens)
        keep -= 1

    minimal = "\n".join(lines[:10]).strip() + "\n"
    return ContextPacket(markdown=minimal, token_estimate=estimate_tokens(minimal))


def write_context_packet(packet: ContextPacket, output_path: Path) -> None:
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(packet.markdown, encoding="utf-8")

