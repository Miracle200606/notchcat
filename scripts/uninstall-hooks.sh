#!/bin/sh
set -eu

CLEAN_SOCKET=0
if [ "${1:-}" = "--clean-socket" ]; then
    CLEAN_SOCKET=1
fi

/usr/bin/python3 - "$CLEAN_SOCKET" <<'EOF'
import json
import os
import sys
import tempfile

clean_socket = sys.argv[1] == "1"
hooks_path = os.path.expanduser("~/.gemini/config/hooks.json")
config_dir = os.path.dirname(hooks_path)

if os.path.exists(hooks_path):
    with open(hooks_path, "r", encoding="utf-8") as f:
        data = json.load(f)
    if isinstance(data, dict) and "notchcat" in data:
        del data["notchcat"]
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
        print(f"Removed 'notchcat' from {hooks_path} (remaining: {', '.join(sorted(data.keys())) or 'none'})")
    else:
        print(f"No 'notchcat' entry in {hooks_path}; nothing changed.")
else:
    print(f"{hooks_path} does not exist; nothing changed.")

if clean_socket:
    run_dir = os.path.expanduser("~/Library/Application Support/NotchCat")
    for name in ("notchcat.sock", "notchcat.lock"):
        p = os.path.join(run_dir, name)
        if os.path.exists(p):
            os.unlink(p)
            print(f"Removed {p}")
EOF
