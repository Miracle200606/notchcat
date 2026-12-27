#!/bin/sh
set -eu

/usr/bin/python3 - <<'EOF'
import json
import os
import shutil
import stat
import tempfile

HOOK_BIN = "/Applications/NotchCat.app/Contents/MacOS/notchcat-hook"


def write_json_atomic(path, data, preserve_mode=None):
    config_dir = os.path.dirname(path)
    os.makedirs(config_dir, exist_ok=True)
    fd, tmp_path = tempfile.mkstemp(prefix=f".{os.path.basename(path)}.", dir=config_dir)
    try:
        with os.fdopen(fd, "w", encoding="utf-8") as f:
            json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=True)
            f.write("\n")
            f.flush()
            os.fsync(f.fileno())
        if preserve_mode is not None:
            os.chmod(tmp_path, stat.S_IMODE(preserve_mode))
        os.replace(tmp_path, path)
    finally:
        if os.path.exists(tmp_path):
            os.unlink(tmp_path)


def backup_once(path):
    bak_path = path + ".notchcat.bak"
    if os.path.exists(path) and not os.path.exists(bak_path):
        shutil.copy2(path, bak_path)
        print(f"Backup created: {bak_path}")


# 1) Antigravity (~/.gemini/config/hooks.json) — top-level "notchcat" namespace
agy_path = os.path.expanduser("~/.gemini/config/hooks.json")
agy_mode = os.stat(agy_path).st_mode if os.path.exists(agy_path) else None
agy_data = {}
if os.path.exists(agy_path):
    backup_once(agy_path)
    with open(agy_path, "r", encoding="utf-8") as f:
        loaded = json.load(f)
    if not isinstance(loaded, dict):
        raise SystemExit(f"ERROR: {agy_path} root is not a JSON object")
    agy_data = loaded

def agy_handler(event):
    return {
        "type": "command",
        "command": f'"{HOOK_BIN}" --agent antigravity {event} 2>/dev/null || printf \'{{}}\\n\'',
        "timeout": 2,
    }

agy_data["notchcat"] = {
    "PreInvocation": [agy_handler("PreInvocation")],
    "PostInvocation": [agy_handler("PostInvocation")],
    "Stop": [agy_handler("Stop")],
    "PostToolUse": [{"matcher": "*", "hooks": [agy_handler("PostToolUse")]}],
}
write_json_atomic(agy_path, agy_data, preserve_mode=agy_mode)
print(f"Updated: {agy_path} (keys: {', '.join(sorted(agy_data.keys()))})")


# 2) ChatGPT / Codex (~/.codex/hooks.json) — merge under "hooks" preserving existing tools (e.g. coopanion)
codex_dir = os.path.expanduser("~/.codex")
codex_path = os.path.expanduser("~/.codex/hooks.json")
if os.path.isdir(codex_dir):
    codex_mode = os.stat(codex_path).st_mode if os.path.exists(codex_path) else 0o600
    codex_data = {}
    if os.path.exists(codex_path):
        backup_once(codex_path)
        with open(codex_path, "r", encoding="utf-8") as f:
            loaded = json.load(f)
        if not isinstance(loaded, dict):
            raise SystemExit(f"ERROR: {codex_path} root is not a JSON object")
        codex_data = loaded

    hooks = codex_data.get("hooks")
    if hooks is None:
        hooks = {}
    if not isinstance(hooks, dict):
        raise SystemExit(f"ERROR: {codex_path} 'hooks' field is not a JSON object")

    def is_notchcat_hook_cmd(cmd):
        if not isinstance(cmd, str):
            return False
        s = cmd.strip()
        return (
            s == HOOK_BIN
            or s.startswith(HOOK_BIN + " ")
            or s == f'"{HOOK_BIN}"'
            or s.startswith(f'"{HOOK_BIN}" ')
            or s == f"'{HOOK_BIN}'"
            or s.startswith(f"'{HOOK_BIN}' ")
        )

    def strip_notchcat(entries):
        if not isinstance(entries, list):
            return []
        cleaned = []
        for entry in entries:
            if not isinstance(entry, dict):
                cleaned.append(entry)
                continue
            inner = entry.get("hooks")
            if isinstance(inner, list):
                kept = [
                    h for h in inner
                    if not (isinstance(h, dict) and is_notchcat_hook_cmd(h.get("command", "")))
                ]
                if kept:
                    new_entry = dict(entry)
                    new_entry["hooks"] = kept
                    cleaned.append(new_entry)
            elif not is_notchcat_hook_cmd(entry.get("command", "")):
                cleaned.append(entry)
        return cleaned

    # Exact events & timeouts matching Coucou (Louis-CFM/coucou HookServer.swift buildCodexHooksData).
    # Note: no "matcher" and no "async" field, and command passes "--agent codex" so Codex stdin drives hook_event_name.
    codex_events = [
        ("SessionStart", 10),
        ("UserPromptSubmit", 10),
        ("PreToolUse", 10),
        ("PermissionRequest", 10),
        ("PostToolUse", 10),
        ("Stop", 10),
        ("SubagentStart", 10),
        ("SubagentStop", 10),
        ("Interrupt", 3),
        ("SessionEnd", 3),
    ]

    for event, timeout in codex_events:
        existing = strip_notchcat(hooks.get(event, []))
        rule = {
            "hooks": [
                {
                    "type": "command",
                    "command": f'"{HOOK_BIN}" --agent codex',
                    "timeout": timeout,
                }
            ]
        }
        existing.append(rule)
        hooks[event] = existing

    codex_data["hooks"] = hooks
    write_json_atomic(codex_path, codex_data, preserve_mode=codex_mode)
    print(f"Updated: {codex_path} (events: {', '.join(sorted(hooks.keys()))})")
    print("Note: If Codex CLI prompts for untrusted hooks, run /hooks inside Codex once to approve NotchCat.")
else:
    print(f"Skipped Codex hooks ({codex_dir} not found).")
EOF
