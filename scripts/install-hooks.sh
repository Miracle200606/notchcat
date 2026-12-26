#!/bin/sh
set -eu

/usr/bin/python3 - <<'EOF'
import json
import os
import shutil
import tempfile

hooks_path = os.path.expanduser("~/.gemini/config/hooks.json")
bak_path = os.path.expanduser("~/.gemini/config/hooks.json.notchcat.bak")
config_dir = os.path.dirname(hooks_path)
os.makedirs(config_dir, exist_ok=True)

data = {}
if os.path.exists(hooks_path):
    if not os.path.exists(bak_path):
        shutil.copy2(hooks_path, bak_path)
        print(f"Backup created: {bak_path}")
    with open(hooks_path, "r", encoding="utf-8") as f:
        loaded = json.load(f)
    if not isinstance(loaded, dict):
        raise SystemExit("ERROR: ~/.gemini/config/hooks.json root is not a JSON object")
    data = loaded

cmd = '"/Applications/NotchCat.app/Contents/MacOS/notchcat-hook" 2>/dev/null || printf \'{}\\n\''
handler = {"type": "command", "command": cmd, "timeout": 2}

data["notchcat"] = {
    "PreInvocation": [handler],
    "PostInvocation": [handler],
    "Stop": [handler],
    "PostToolUse": [{"matcher": "*", "hooks": [handler]}],
}

fd, tmp_path = tempfile.mkstemp(prefix=".hooks.json.", dir=config_dir)
try:
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump(data, f, ensure_ascii=False, indent=2, sort_keys=True)
        f.write("\n")
        f.flush()
        os.fsync(f.fileno())
    os.replace(tmp_path, hooks_path)
finally:
    if os.path.exists(tmp_path):
        os.unlink(tmp_path)

with open(hooks_path, "r", encoding="utf-8") as f:
    check = json.load(f)
assert "notchcat" in check and "PreToolUse" not in check["notchcat"]
assert "PostToolUse" in check["notchcat"] and "matcher" in check["notchcat"]["PostToolUse"][0]
print(f"Updated: {hooks_path} (keys: {', '.join(sorted(check.keys()))})")
EOF
