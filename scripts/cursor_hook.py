#!/usr/bin/python3
"""Read-only Cursor/Grok Build observer. Forward no messages, tool arguments or results."""
import http.client
import json
import os
import re
import sys


EVENTS = ("beforeSubmitPrompt", "preToolUse", "postToolUse", "postToolUseFailure", "stop", "sessionEnd")


def event_for(hook, only_chat=None):
    chat = hook.get("conversation_id") or hook.get("session_id")
    if not isinstance(chat, str) or not re.fullmatch(r"[A-Za-z0-9_-]{1,128}", chat):
        return None
    if only_chat and chat != only_chat:
        return None
    name = hook.get("hook_event_name")
    if name not in EVENTS:
        return None
    if name == "sessionEnd":
        status = "closed"
    elif name == "stop":
        outcome = hook.get("status")
        status = outcome if outcome in ("error", "aborted") else "done"
    elif name == "preToolUse" and hook.get("tool_name") in ("AskQuestion", "AskUserQuestion"):
        status = "waiting"
    else:
        status = "thinking"
    event = {"session_id": chat, "hook_event_name": "CursorStatus", "status": status}
    roots = hook.get("workspace_roots")
    if isinstance(roots, list) and roots and isinstance(roots[0], str):
        root = os.path.normpath(roots[0])
        if os.path.isabs(root) and root not in ("/", os.path.expanduser("~")):
            event["title"] = os.path.basename(root)[:46]
    return event


def main(port=47823, only_chat=None):
    try:
        event = event_for(json.load(sys.stdin), only_chat)
        if event:
            conn = http.client.HTTPConnection("127.0.0.1", port, timeout=0.25)
            try:
                conn.request("POST", "/", json.dumps(event), {"X-Juggle": "1", "Content-Type": "application/json"})
                conn.getresponse().close()
            finally:
                conn.close()
    except (ValueError, AttributeError, TypeError, RecursionError, OSError, http.client.HTTPException):
        pass  # Missing widget or bad input must never interrupt the agent.
    print("{}")


if __name__ == "__main__":
    main()
