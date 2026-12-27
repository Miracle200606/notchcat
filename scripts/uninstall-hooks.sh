#!/bin/sh
set -eu

CLEAN_SOCKET=0
if [ "${1:-}" = "--clean-socket" ]; then
    CLEAN_SOCKET=1
fi

/usr/bin/python3 - "$CLEAN_SOCKET" <<'EOF'
import json
import os
import stat
import sys
import tempfile

clean_socket = sys.argv[1] == "1"


HOOK_BIN = "/Applications/NotchCat.app/Contents/MacOS/notchcat-hook"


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


def write_json_atomic(path, data, preserve_mode=None):
    config_dir = os.path.dirname(path)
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


# 1) Remove "notchcat" from Antigravity hooks.json
hooks_path = os.path.expanduser("~/.gemini/config/hooks.json")
if os.path.exists(hooks_path):
    mode = os.stat(hooks_path).st_mode
    with open(hooks_path, "r", encoding="utf-8") as f:
        data = json.load(f)
    if isinstance(data, dict) and "notchcat" in data:
        del data["notchcat"]
        write_json_atomic(hooks_path, data, preserve_mode=mode)
        print(f"Removed 'notchcat' from {hooks_path} (remaining: {', '.join(sorted(data.keys())) or 'none'})")
    else:
        print(f"No 'notchcat' entry in {hooks_path}; nothing changed.")
else:
    print(f"{hooks_path} does not exist; nothing changed.")


# 2) Remove only notchcat-hook handlers from Codex hooks.json
codex_path = os.path.expanduser("~/.codex/hooks.json")
if os.path.exists(codex_path):
    mode = os.stat(codex_path).st_mode
    with open(codex_path, "r", encoding="utf-8") as f:
        data = json.load(f)
    hooks = data.get("hooks") if isinstance(data, dict) else None
    removed = 0
    if isinstance(hooks, dict):
        empty_events = []
        for event, entries in list(hooks.items()):
            if not isinstance(entries, list):
                continue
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
                    removed += len(inner) - len(kept)
                    if kept:
                        new_entry = dict(entry)
                        new_entry["hooks"] = kept
                        cleaned.append(new_entry)
                elif is_notchcat_hook_cmd(entry.get("command", "")):
                    removed += 1
                else:
                    cleaned.append(entry)
            if cleaned:
                hooks[event] = cleaned
            else:
                empty_events.append(event)
        for ev in empty_events:
            del hooks[ev]
        if removed > 0:
            data["hooks"] = hooks
            write_json_atomic(codex_path, data, preserve_mode=mode)
            print(f"Removed {removed} notchcat-hook handler(s) from {codex_path} (remaining events: {', '.join(sorted(hooks.keys())) or 'none'})")
        else:
            print(f"No 'notchcat-hook' entries in {codex_path}; nothing changed.")
else:
    print(f"{codex_path} does not exist; nothing changed.")


if clean_socket:
    run_dir = os.path.expanduser("~/Library/Application Support/NotchCat")
    for name in ("notchcat.sock", "notchcat.lock"):
        p = os.path.join(run_dir, name)
        if os.path.exists(p):
            os.unlink(p)
            print(f"Removed {p}")
EOF
