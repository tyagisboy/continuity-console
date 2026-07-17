from __future__ import annotations

import argparse
import json
from pathlib import Path

from .adapters import ClaudeCodeAdapter, CodexProjectsAdapter, CursorAdapter
from .engine import ContinuityEngine


ADAPTERS = {
    "cursor": CursorAdapter,
    "claude_code": ClaudeCodeAdapter,
    "codex_projects": CodexProjectsAdapter,
}


def _resolve_root(path: str) -> Path:
    return Path(path).expanduser().resolve()


def _read_text_arg(text: str, text_file: str) -> str:
    if text:
        return text
    if text_file:
        return Path(text_file).read_text(encoding="utf-8")
    return ""


def _install_cursor_integration(project_root: Path, cli_entry: Path, force: bool = False) -> None:
    cursor_dir = project_root / ".cursor"
    hooks_dir = cursor_dir / "hooks"
    hooks_dir.mkdir(parents=True, exist_ok=True)

    before_hook = hooks_dir / "ac-before-submit.ps1"
    after_hook = hooks_dir / "ac-after-response.ps1"
    hooks_json = cursor_dir / "hooks.json"

    tool_root = cli_entry.parent.parent
    tool_root_ps = str(tool_root).replace("\\", "\\\\")

    if force or not before_hook.exists():
        before_hook.write_text(
            f"""
$toolRoot = "{tool_root_ps}"
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\\..")).Path
Push-Location $toolRoot
try {{
$raw = [Console]::In.ReadToEnd()
if (-not [string]::IsNullOrWhiteSpace($raw)) {{
  $tmp = Join-Path $env:TEMP ("ac_cursor_before_" + [guid]::NewGuid().ToString() + ".json")
  Set-Content -Path $tmp -Value $raw -Encoding UTF8 -NoNewline
  python -m agent_continuity.cli capture --project-root "$projectRoot" --source-ide cursor --role user --payload-file $tmp | Out-Null
  python -m agent_continuity.cli build-packet --project-root "$projectRoot" --source-ide cursor --payload-file $tmp | Out-Null
  Remove-Item $tmp -Force -ErrorAction SilentlyContinue
}}
[Console]::Out.WriteLine('{{"continue":true}}')
}} finally {{
  Pop-Location
}}
""".strip()
            + "\n",
            encoding="utf-8",
        )

    if force or not after_hook.exists():
        after_hook.write_text(
            f"""
$toolRoot = "{tool_root_ps}"
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\\..")).Path
Push-Location $toolRoot
try {{
$raw = [Console]::In.ReadToEnd()
if (-not [string]::IsNullOrWhiteSpace($raw)) {{
  $tmp = Join-Path $env:TEMP ("ac_cursor_after_" + [guid]::NewGuid().ToString() + ".json")
  Set-Content -Path $tmp -Value $raw -Encoding UTF8 -NoNewline
  python -m agent_continuity.cli capture --project-root "$projectRoot" --source-ide cursor --role assistant --payload-file $tmp | Out-Null
  Remove-Item $tmp -Force -ErrorAction SilentlyContinue
}}
[Console]::Out.WriteLine('{{}}')
}} finally {{
  Pop-Location
}}
""".strip()
            + "\n",
            encoding="utf-8",
        )

    hooks_config = {
        "version": 1,
        "hooks": {
            "beforeSubmitPrompt": [
                {
                    "command": 'powershell -NoProfile -ExecutionPolicy Bypass -File ".cursor/hooks/ac-before-submit.ps1"',
                    "timeout": 20,
                    "failClosed": False,
                }
            ],
            "afterAgentResponse": [
                {
                    "command": 'powershell -NoProfile -ExecutionPolicy Bypass -File ".cursor/hooks/ac-after-response.ps1"',
                    "timeout": 20,
                    "failClosed": False,
                }
            ],
        },
    }
    if force or not hooks_json.exists():
        hooks_json.write_text(json.dumps(hooks_config, indent=2), encoding="utf-8")


def _install_generic_adapter_files(project_root: Path, ide: str, cli_entry: Path, force: bool = False) -> None:
    adapter_dir = project_root / ".agent-continuity" / "adapters" / ide
    adapter_dir.mkdir(parents=True, exist_ok=True)
    capture_script = adapter_dir / "capture.ps1"
    packet_script = adapter_dir / "build-packet.ps1"
    config_file = adapter_dir / "adapter-config.json"

    tool_root = cli_entry.parent.parent
    tool_root_ps = str(tool_root).replace("\\", "\\\\")

    if force or not capture_script.exists():
        capture_script.write_text(
            f"""
param([string]$PayloadFile)
if (-not $PayloadFile) {{ throw "PayloadFile is required." }}
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\\..\\..")).Path
Push-Location "{tool_root_ps}"
try {{
  python -m agent_continuity.cli capture --project-root "$projectRoot" --source-ide {ide} --payload-file $PayloadFile
}} finally {{
  Pop-Location
}}
""".strip()
            + "\n",
            encoding="utf-8",
        )
    if force or not packet_script.exists():
        packet_script.write_text(
            f"""
param([string]$PayloadFile)
if (-not $PayloadFile) {{ throw "PayloadFile is required." }}
$projectRoot = (Resolve-Path (Join-Path $PSScriptRoot "..\\..\\..")).Path
Push-Location "{tool_root_ps}"
try {{
  python -m agent_continuity.cli build-packet --project-root "$projectRoot" --source-ide {ide} --payload-file $PayloadFile
}} finally {{
  Pop-Location
}}
""".strip()
            + "\n",
            encoding="utf-8",
        )
    if force or not config_file.exists():
        config_file.write_text(
            json.dumps(
                {
                    "ide": ide,
                    "capture_script": str(capture_script).replace("\\", "/"),
                    "build_packet_script": str(packet_script).replace("\\", "/"),
                    "packet_output": ".agent-continuity/current-context-packet.md",
                },
                indent=2,
            ),
            encoding="utf-8",
        )


def cmd_init(args: argparse.Namespace) -> int:
    root = _resolve_root(args.project_root)
    engine = ContinuityEngine(root)
    engine.init(overwrite_config=args.force)
    print(f"Initialized continuity store at {root / '.agent-continuity'}")
    return 0


def cmd_capture(args: argparse.Namespace) -> int:
    root = _resolve_root(args.project_root)
    engine = ContinuityEngine(root)
    engine.init()
    adapter = ADAPTERS[args.source_ide]()
    payload = None

    if args.payload_file:
        raw = Path(args.payload_file).read_text(encoding="utf-8")
        payload = adapter.parse_payload(raw)
        role = args.role or payload.role
        text = payload.text
        conversation_id = payload.conversation_id
    else:
        text = _read_text_arg(args.text, args.text_file)
        role = args.role or "user"
        conversation_id = args.conversation_id or ""

    if not text.strip():
        print("No text provided for capture.")
        return 0
    result = engine.capture_event(role=role, source_ide=args.source_ide, text=text, conversation_id=conversation_id)
    token_info = {}
    if payload is not None and payload.token_usage is not None:
        token_info = {
            "input_tokens": payload.token_usage.input_tokens,
            "output_tokens": payload.token_usage.output_tokens,
            "cache_read_tokens": payload.token_usage.cache_read_tokens,
            "cache_write_tokens": payload.token_usage.cache_write_tokens,
            "total_tokens": payload.token_usage.total_tokens,
            "token_source": payload.token_usage.token_source,
            "runtime": payload.token_usage.runtime,
        }
    print(
        json.dumps(
            {
                "event_id": result.event_id,
                "decisions_added": result.decisions_added,
                "constraints_added": result.constraints_added,
                "entities_linked": result.entities_linked,
                "files_linked": result.files_linked,
                **token_info,
            }
        )
    )
    return 0


def cmd_build_packet(args: argparse.Namespace) -> int:
    root = _resolve_root(args.project_root)
    engine = ContinuityEngine(root)
    engine.init()
    adapter = ADAPTERS[args.source_ide]()
    if args.payload_file:
        raw = Path(args.payload_file).read_text(encoding="utf-8")
        payload = adapter.parse_payload(raw)
        prompt = payload.text
    else:
        prompt = _read_text_arg(args.prompt, args.prompt_file)
    packet = engine.build_packet(prompt=prompt, source_ide=args.source_ide, budget=args.budget)
    output = root / ".agent-continuity" / "current-context-packet.md"
    print(json.dumps({"packet_path": str(output), "token_estimate": packet.token_estimate}))
    return 0


def cmd_status(args: argparse.Namespace) -> int:
    root = _resolve_root(args.project_root)
    engine = ContinuityEngine(root)
    engine.init()
    status = engine.status()
    if args.as_json:
        print(json.dumps(status, indent=2))
        return 0

    print("Agent Continuity Status")
    print("-----------------------")
    print(f"DB Path             : {status['db_path']}")
    print(f"Last Event Time     : {status['last_event_ts'] or '(none)'}")
    print(f"Last Event Source   : {status['last_event_source'] or '(none)'}")
    print(f"Packet Exists       : {status['packet_exists']}")
    print("")
    print("Counts:")
    for k, v in status["counts"].items():
        print(f"  - {k}: {v}")
    print("")
    print("Latest Locked Decisions:")
    decisions = status.get("latest_locked_decisions", [])
    if not decisions:
        print("  - (none yet)")
    else:
        for d in decisions:
            print(f"  - {d}")
    return 0


def cmd_install_adapter(args: argparse.Namespace) -> int:
    root = _resolve_root(args.project_root)
    ContinuityEngine(root).init()
    ide = args.ide
    cli_entry = Path(__file__).resolve()
    if ide == "cursor":
        _install_cursor_integration(root, cli_entry=cli_entry, force=args.force)
    elif ide in ("claude_code", "codex_projects"):
        _install_generic_adapter_files(root, ide=ide, cli_entry=cli_entry, force=args.force)
    else:
        raise ValueError(f"Unsupported adapter: {ide}")
    print(f"Installed adapter: {ide}")
    return 0


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(prog="agent-continuity")
    sub = parser.add_subparsers(dest="command", required=True)

    p_init = sub.add_parser("init", help="Initialize continuity database and config.")
    p_init.add_argument("--project-root", default=".")
    p_init.add_argument("--force", action="store_true")
    p_init.set_defaults(func=cmd_init)

    p_capture = sub.add_parser("capture", help="Capture event text into memory graph.")
    p_capture.add_argument("--project-root", default=".")
    p_capture.add_argument("--source-ide", choices=list(ADAPTERS.keys()), required=True)
    p_capture.add_argument("--role", choices=["user", "assistant", "system"], default="")
    p_capture.add_argument("--conversation-id", default="")
    p_capture.add_argument("--text", default="")
    p_capture.add_argument("--text-file", default="")
    p_capture.add_argument("--payload-file", default="")
    p_capture.set_defaults(func=cmd_capture)

    p_packet = sub.add_parser("build-packet", help="Build token-budgeted context packet.")
    p_packet.add_argument("--project-root", default=".")
    p_packet.add_argument("--source-ide", choices=list(ADAPTERS.keys()), required=True)
    p_packet.add_argument("--prompt", default="")
    p_packet.add_argument("--prompt-file", default="")
    p_packet.add_argument("--payload-file", default="")
    p_packet.add_argument("--budget", type=int, default=None)
    p_packet.set_defaults(func=cmd_build_packet)

    p_status = sub.add_parser("status", help="Show continuity health.")
    p_status.add_argument("--project-root", default=".")
    p_status.add_argument("--as-json", action="store_true")
    p_status.set_defaults(func=cmd_status)

    p_adapter = sub.add_parser("install-adapter", help="Install IDE-specific bridge files.")
    p_adapter.add_argument("--project-root", default=".")
    p_adapter.add_argument("--ide", choices=list(ADAPTERS.keys()), required=True)
    p_adapter.add_argument("--force", action="store_true")
    p_adapter.set_defaults(func=cmd_install_adapter)

    return parser


def main() -> int:
    parser = build_parser()
    args = parser.parse_args()
    return int(args.func(args))


if __name__ == "__main__":
    raise SystemExit(main())

