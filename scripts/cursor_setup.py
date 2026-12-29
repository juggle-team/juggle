#!/usr/bin/python3
"""Install or remove only this checkout's native Cursor observer."""
import argparse
import json
import os
from pathlib import Path
import re
import shlex
import tempfile

from cursor_hook import EVENTS


def configure(path, remove=False, trial=None):
    if path.is_symlink():
        raise ValueError("Refusing to replace a symlinked hooks file")
    if trial and not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", trial):
        raise ValueError("Invalid conversation id")
    script = Path(__file__).resolve().with_name("agent-trial.py" if trial else "cursor_hook.py")
    command = shlex.join(["/usr/bin/python3", "-B", str(script)] + ([trial] if trial else []))
    original = path.read_bytes() if path.exists() else None
    if not original and remove:
        return
    data = json.loads(original) if original is not None else {"version": 1, "hooks": {}}
    if data.get("version") != 1 or not isinstance(data.get("hooks"), dict):
        raise ValueError("Unexpected Cursor hook format; left unchanged")
    hooks = data["hooks"]
    entry = {"command": command, "timeout": 2, "failClosed": False}
    changed = False
    for event in EVENTS:
        entries = hooks.get(event, [])
        if not isinstance(entries, list):
            raise ValueError(f"Expected a list for {event}")
        if remove and entry in entries:
            entries.remove(entry)
            if not entries:
                del hooks[event]
            changed = True
        elif not remove and not any(item.get("command") == command for item in entries):
            hooks[event] = entries + [entry]
            changed = True
    if not changed:
        return
    path.parent.mkdir(parents=True, exist_ok=True)
    backup = path.with_name("hooks.json.before-juggle")
    if original is not None and not remove and not backup.exists():
        with os.fdopen(os.open(backup, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600), "wb") as out:
            out.write(original)
    content = json.dumps(data, indent=2, ensure_ascii=False).encode()
    if remove and backup.is_file() and not backup.is_symlink():
        saved = backup.read_bytes()
        if json.loads(saved) == data:
            content = saved  # Also restore original formatting if no unrelated settings changed.
    with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
        tmp.write(content)
        if original is not None:
            os.fchmod(tmp.fileno(), path.stat().st_mode & 0o777)
    try:
        if (path.read_bytes() if path.exists() else None) != original:
            raise RuntimeError("Cursor hooks changed concurrently; please retry")
        os.replace(tmp.name, path)
    finally:
        Path(tmp.name).unlink(missing_ok=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--remove", action="store_true")
    parser.add_argument("--trial", metavar="CHAT", help="only this chat, using the isolated app on port 47824")
    args = parser.parse_args()
    configure(Path.home() / ".cursor/hooks.json", args.remove, args.trial)
