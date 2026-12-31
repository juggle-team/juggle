#!/usr/bin/env python3
"""End-to-end tests: run the built Juggle in a throwaway home folder and drive it the way Claude does.

Juggle is started with JUGGLE_HOME (a new, empty home) and JUGGLE_PORT (a free port), so it runs beside
the user's own Juggle without touching its list. Each scenario sends what Claude Code's hooks or the
Chrome extension send, or writes what Claude Code writes, and reads the list Juggle saves.

Usage: python3 scripts/e2e.py [path to the Juggle binary]   (default: .build/release/Juggle)
"""

import json
import os
import random
import shutil
import signal
import socket
import subprocess
import sys
import tempfile
import time
import urllib.error
import urllib.request

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
BINARY = sys.argv[1] if len(sys.argv) > 1 else os.path.join(ROOT, ".build/release/Juggle")
WAIT = 6.0  # seconds a change may take to show in the saved list


def free_port():
    # Below the range the system hands out for outgoing connections (49152 and up): a port from there,
    # free when checked, can be taken by any app's connection before Juggle listens on it.
    while True:
        port = random.randint(20000, 48999)
        with socket.socket() as s:
            try:
                s.bind(("127.0.0.1", port))
            except OSError:
                continue
        return port


class Juggle:
    def __init__(self, only_working=False):
        self.home = tempfile.mkdtemp(prefix="juggle-e2e-")
        self.claude = os.path.join(self.home, ".claude")
        for sub in ("projects", "sessions"):
            os.makedirs(os.path.join(self.claude, sub))
        self.state = os.path.join(self.home, "Library/Application Support/Juggle/state.json")
        self.children = []
        self.log = os.path.join(self.home, "juggle.log")
        self.port = free_port()
        env = dict(os.environ, JUGGLE_HOME=self.home, JUGGLE_PORT=str(self.port),
                   JUGGLE_ONLY_WORKING="1" if only_working else "0")
        with open(self.log, "w") as log:
            self.app = subprocess.Popen([BINARY], env=env, stdout=log, stderr=log)
        deadline = time.time() + 20
        while time.time() < deadline and self.app.poll() is None:
            try:
                socket.create_connection(("127.0.0.1", self.port), timeout=0.2).close()
                return
            except OSError:
                time.sleep(0.1)
        with open(self.log) as f:
            output = f.read()[-2000:]
        code = self.app.poll()
        self.stop()
        raise SystemExit(f"Juggle did not start listening on port {self.port} (exit code {code}):\n{output}")

    def stop(self):
        for c in self.children:
            if c.poll() is None:
                c.kill()
        if self.app.poll() is None:
            self.app.send_signal(signal.SIGTERM)  # (it quits the ordinary way, saving its list)
            try:
                self.app.wait(5)
            except subprocess.TimeoutExpired:
                self.app.kill()
        shutil.rmtree(self.home, ignore_errors=True)

    def post(self, payload, ours=True, extra_headers=None):
        headers = {"Content-Type": "application/json", **(extra_headers or {})}
        if ours:
            headers["X-Juggle"] = "1"
        req = urllib.request.Request(f"http://127.0.0.1:{self.port}/event", json.dumps(payload).encode(), headers)
        try:
            with urllib.request.urlopen(req, timeout=3) as r:
                return r.status
        except urllib.error.HTTPError as e:
            return e.code

    def saved_text(self):
        try:
            with open(self.state) as f:
                return f.read()
        except OSError:
            return ""

    def rows(self):
        try:
            with open(self.state) as f:
                return {s["id"]: s for s in json.load(f).get("sessions", [])}
        except (OSError, ValueError):
            return {}

    def wait_for(self, what, test):
        deadline = time.time() + WAIT
        while time.time() < deadline:
            if test(self.rows()):
                return
            time.sleep(0.2)
        raise AssertionError(f"{what} (rows: {sorted(self.rows())})")

    def running_claude(self, session_id, first_message="e2e", cwd="/tmp/juggle-e2e"):
        """A process standing in for a running `claude`, with the files Claude Code keeps for it."""
        # (A link named `claude`: Juggle checks that a session's process is Claude Code, by its name.)
        link = os.path.join(self.home, "bin", "claude")
        if not os.path.exists(link):
            os.makedirs(os.path.dirname(link), exist_ok=True)
            os.symlink("/bin/sleep", link)
        child = subprocess.Popen([link, "600"])
        self.children.append(child)
        project = os.path.join(self.claude, "projects", cwd.replace("/", "-"))
        os.makedirs(project, exist_ok=True)
        transcript = os.path.join(project, session_id + ".jsonl")
        with open(transcript, "w") as f:
            f.write(json.dumps({"type": "user", "message": {"role": "user", "content": first_message}, "cwd": cwd,
                                "sessionId": session_id, "entrypoint": "cli"}) + "\n")
        with open(os.path.join(self.claude, "sessions", f"{child.pid}.json"), "w") as f:
            json.dump({"pid": child.pid, "sessionId": session_id, "cwd": cwd, "startedAt": int(time.time() * 1000)}, f)
        return child, transcript


def only_working(test):
    """A test with "In Use" chosen under "Show Sessions": a session is listed only once it works."""
    test.only_working = True
    return test


def hook(event, session_id, transcript, **extra):
    return dict(hook_event_name=event, session_id=session_id, cwd="/tmp/juggle-e2e", transcript_path=transcript, **extra)


def test_cli_session_follows_its_hooks_and_leaves_when_its_process_ends(j):
    sid = "e2e00000-0000-4000-8000-000000000001"
    child, transcript = j.running_claude(sid, first_message="Make the e2e test pass")
    assert j.post(hook("SessionStart", sid, transcript)) == 200
    j.wait_for("a started session is listed", lambda r: sid in r)
    j.post(hook("UserPromptSubmit", sid, transcript, prompt="Make the e2e test pass"))
    j.wait_for("a prompt makes it think, titled by the prompt",
               lambda r: r.get(sid, {}).get("status") == "thinking" and r[sid].get("title") == "Make the e2e test pass")
    j.post(hook("Notification", sid, transcript, notification_type="permission_prompt"))
    j.wait_for("a permission prompt makes it wait for you", lambda r: r.get(sid, {}).get("status") == "waiting")
    j.post(hook("Stop", sid, transcript))
    j.wait_for("a finished turn makes it done", lambda r: r.get(sid, {}).get("status") == "done")
    child.kill()
    j.wait_for("it leaves when its process ends", lambda r: sid not in r)


def test_cli_session_without_hooks_is_found_on_disk(j):
    sid = "e2e00000-0000-4000-8000-000000000002"
    child, _ = j.running_claude(sid)
    j.wait_for("a running session with no hooks is found from its files", lambda r: sid in r)
    child.kill()
    j.wait_for("and leaves when its process ends", lambda r: sid not in r)


def test_a_session_is_named_mid_turn_and_again_every_few_messages(j):
    # A stand-in `claude` that answers with how many times it was asked.
    command = os.path.join(j.home, ".local/bin/claude")
    os.makedirs(os.path.dirname(command))
    with open(command, "w") as f:
        f.write(f'#!/bin/bash\ncat >> "{j.home}/asked"\necho x >> "{j.home}/count"\n'
                f'echo "Name $(grep -c x "{j.home}/count")"\n')
    os.chmod(command, 0o755)
    sid = "e2e00000-0000-4000-8000-000000000015"
    _, transcript = j.running_claude(sid, first_message="message 0")

    def say(kind, n, content):
        with open(transcript, "a") as f:
            f.write(json.dumps({"type": kind, "uuid": f"{kind}-{n}", "timestamp": f"2026-01-01T00:00:0{n}Z",
                                "message": {"role": kind, "content": content}}, separators=(",", ":")) + "\n")

    def prompt(n):
        say("user", n, f"message {n}")
        j.post(hook("UserPromptSubmit", sid, transcript, prompt=f"message {n}"))

    prompt(1)
    say("assistant", 1, [{"type": "text", "text": "Looking at the login page."}])
    j.wait_for("it is named while its first turn still runs",
               lambda r: r.get(sid, {}).get("focusTitle") == "Name 1" and r[sid]["status"] == "thinking")
    title = j.rows()[sid]["title"]
    assert title == "message 0", f"the name Claude's own windows use is kept, not {title!r}"
    for n in range(2, 5):
        prompt(n)
    time.sleep(4)
    assert j.rows()[sid]["focusTitle"] == "Name 1", "not renamed at every message"
    prompt(5)
    j.wait_for("it is named again after four more", lambda r: r.get(sid, {}).get("focusTitle") == "Name 2")
    with open(os.path.join(j.home, "asked")) as f:
        assert "Looking at the login page." in f.read(), "the reply is part of what it is named by"


def test_session_end_closes_it(j):
    sid = "e2e00000-0000-4000-8000-000000000003"
    _, transcript = j.running_claude(sid)
    j.post(hook("SessionStart", sid, transcript))
    j.wait_for("listed", lambda r: sid in r)
    j.post(hook("SessionEnd", sid, transcript))
    j.wait_for("SessionEnd takes it out", lambda r: sid not in r)


def test_chat_tabs_follow_the_extension(j):
    open_chat = {"hook_event_name": "ExternalOpen", "chats": ["e2e-chat-1"], "code": [], "extension_version": "e2e"}
    assert j.post(open_chat) == 200
    j.wait_for("a chat open in a tab is listed", lambda r: any("e2e-chat-1" in k for k in r))
    j.post({"hook_event_name": "ExternalOpen", "chats": [], "code": [], "extension_version": "e2e"})
    j.wait_for("it leaves when its tab closes", lambda r: not any("e2e-chat-1" in k for k in r))


def test_a_chat_closed_and_opened_again_is_listed_again(j):
    def tabs(*chats):
        return {"hook_event_name": "ExternalOpen", "chats": list(chats), "code": [], "extension_version": "e2e"}
    j.post(tabs("e2e-chat-2"))
    j.wait_for("listed", lambda r: "web-e2e-chat-2" in r)
    j.post(tabs())
    j.wait_for("gone with its tab", lambda r: "web-e2e-chat-2" not in r)
    j.post(tabs("e2e-chat-2"))
    j.wait_for("back when a tab shows it again", lambda r: "web-e2e-chat-2" in r)


def test_two_chrome_profiles_keep_their_own_tabs(j):
    def tabs(instance, at, *chats):
        return {"hook_event_name": "ExternalOpen", "chats": list(chats), "code": [], "extension_version": "e2e",
                "instance": instance, "taken_at": at}
    j.post(tabs("profile-a", 1000, "e2e-chat-a"))
    j.post(tabs("profile-b", 1000, "e2e-chat-b"))
    j.wait_for("both profiles' chats are listed", lambda r: {"web-e2e-chat-a", "web-e2e-chat-b"} <= set(r))
    j.post(tabs("profile-a", 900))  # an older report from profile A, arriving late
    time.sleep(1.5)
    assert "web-e2e-chat-a" in j.rows(), "a late, older report took a chat away"
    j.post(tabs("profile-a", 2000))
    j.wait_for("profile A's tab closed: only its chat leaves",
               lambda r: "web-e2e-chat-a" not in r and "web-e2e-chat-b" in r)


def test_what_a_session_asks_is_never_saved(j):
    sid = "e2e00000-0000-4000-8000-000000000005"
    _, transcript = j.running_claude(sid)
    j.post(hook("UserPromptSubmit", sid, transcript, prompt="Run the tests"))
    j.wait_for("working", lambda r: r.get(sid, {}).get("status") == "thinking")
    j.post(hook("PreToolUse", sid, transcript, tool_name="Bash", tool_use_id="toolu_1",
                tool_input={"command": "npm test --e2e-private-marker"}))
    j.post(hook("Notification", sid, transcript, notification_type="permission_prompt",
                message="Claude needs your permission to use Bash"))
    j.wait_for("the prompt makes it wait", lambda r: r.get(sid, {}).get("status") == "waiting")
    time.sleep(1.5)  # (a save is gathered for a second)
    saved = j.saved_text()
    assert "e2e-private-marker" not in saved and "Allow Bash" not in saved, "the ask reached the saved list"


def test_a_parallel_call_that_ends_does_not_end_the_wait(j):
    sid = "e2e00000-0000-4000-8000-000000000006"
    _, transcript = j.running_claude(sid)
    j.post(hook("UserPromptSubmit", sid, transcript, prompt="Look around"))
    j.post(hook("PreToolUse", sid, transcript, tool_name="Read", tool_use_id="toolu_r", tool_input={"file_path": "/tmp/a.txt"}))
    j.post(hook("PreToolUse", sid, transcript, tool_name="Bash", tool_use_id="toolu_b", tool_input={"command": "make"}))
    j.post(hook("Notification", sid, transcript, notification_type="permission_prompt"))
    j.wait_for("waiting on the Bash call", lambda r: r.get(sid, {}).get("status") == "waiting")
    j.post(hook("PostToolUse", sid, transcript, tool_name="Read", tool_use_id="toolu_r"))
    j.post(hook("PreToolUse", sid, transcript, tool_name="Grep", tool_use_id="toolu_s", agent_id="agent-1",
                tool_input={"pattern": "x"}))
    time.sleep(1.5)
    assert j.rows().get(sid, {}).get("status") == "waiting", "another call's end, or a subagent's call, ended the wait"
    j.post(hook("PostToolUse", sid, transcript, tool_name="Bash", tool_use_id="toolu_b"))
    j.wait_for("the asked call's end does", lambda r: r.get(sid, {}).get("status") == "thinking")


def test_a_question_needs_you_at_once(j):
    sid = "e2e00000-0000-4000-8000-000000000007"
    _, transcript = j.running_claude(sid)
    j.post(hook("UserPromptSubmit", sid, transcript, prompt="Pick one"))
    j.post(hook("PreToolUse", sid, transcript, tool_name="AskUserQuestion", tool_use_id="toolu_q",
                tool_input={"questions": [{"question": "Which one?"}]}))
    j.wait_for("a question waits for you", lambda r: r.get(sid, {}).get("status") == "waiting")


def test_codex_hook_events_list_no_claude_session(j):
    thread = "e2e00000-0000-4000-8000-0000000000c0"
    payload = {"hook_event_name": "PermissionRequest", "session_id": thread, "turn_id": "t1", "cwd": "/tmp/juggle-e2e",
               "tool_name": "Bash", "tool_input": {"command": "cargo test"}, "transcript_path": None,
               "model": "m", "permission_mode": "default"}
    assert j.post(payload, extra_headers={"X-Juggle-Source": "codex"}) == 200
    time.sleep(1.5)
    assert not any(thread in k for k in j.rows()), "a Codex hook event made a row of its own"


def test_requests_from_elsewhere_are_refused(j):
    sid = "e2e00000-0000-4000-8000-000000000004"
    assert j.post(hook("SessionStart", sid, ""), ours=False) == 403
    time.sleep(1.5)
    assert sid not in j.rows(), "a request without Juggle's header changed the list"


@only_working
def test_a_session_only_opened_is_not_listed_until_it_works(j):
    sid = "e2e00000-0000-4000-8000-000000000006"
    child, transcript = j.running_claude(sid, first_message="Only opened")
    j.post(hook("SessionStart", sid, transcript))
    time.sleep(1.5)
    assert sid not in j.rows(), "a session that was only started is listed"
    j.post(hook("UserPromptSubmit", sid, transcript, prompt="Now it works"))
    j.wait_for("a prompt lists it, working", lambda r: r.get(sid, {}).get("status") == "thinking")
    j.post(hook("Stop", sid, transcript))
    j.wait_for("finished, it stays", lambda r: r.get(sid, {}).get("status") == "done")
    child.kill()
    j.wait_for("it leaves when its process ends", lambda r: sid not in r)


@only_working
def test_a_chat_tab_is_listed_only_once_it_works_and_not_again_when_reopened(j):
    def tabs(*chats):
        return {"hook_event_name": "ExternalOpen", "chats": list(chats), "code": [], "extension_version": "e2e"}

    def status(state):
        return {"hook_event_name": "ExternalStatus", "session_id": "web-e2e-chat-3", "status": state,
                "title": "E2E chat", "url": "https://claude.ai/chat/e2e-chat-3", "source": "Chrome"}
    j.post(tabs("e2e-chat-3"))
    j.post(status("done"))
    time.sleep(1.5)
    assert "web-e2e-chat-3" not in j.rows(), "a chat only opened in a tab is listed"
    j.post(status("thinking"))
    j.wait_for("listed once it works", lambda r: r.get("web-e2e-chat-3", {}).get("status") == "thinking")
    j.post(status("done"))
    j.wait_for("finished, it stays", lambda r: r.get("web-e2e-chat-3", {}).get("status") == "done")
    j.post(tabs())
    j.wait_for("gone with its tab", lambda r: "web-e2e-chat-3" not in r)
    j.post(tabs("e2e-chat-3"))
    j.post(status("done"))
    time.sleep(1.5)
    assert "web-e2e-chat-3" not in j.rows(), "a finished chat came back when its tab opened again"


@only_working
def test_a_code_session_claude_ai_says_is_working_is_listed_at_once(j):
    """claude.ai's list of Code sessions says one an open tab shows is working: listed, working, at once."""
    j.post({"hook_event_name": "ExternalOpen", "chats": [], "code": ["session_e2e0001"], "extension_version": "e2e"})
    stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())
    j.post({"hook_event_name": "ExternalCode", "source": "Chrome", "account": "you@work.com", "extension_version": "e2e",
            "sessions": [{"id": "session_e2e0001", "title": "Port the CSV parser", "status": "working", "updated_at": stamp}]})
    j.wait_for("listed while it works", lambda r: r.get("web-session_e2e0001", {}).get("status") == "thinking")


def test_a_code_session_archived_on_claude_ai_leaves_though_its_tab_is_open(j):
    """claude.ai's list of Code sessions has no archived ones: missing from a whole list, a session leaves."""
    stamp = time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime())

    def code(*ids, complete=True):
        return {"hook_event_name": "ExternalCode", "source": "Chrome", "account": "you@work.com", "extension_version": "e2e",
                "sessions": [{"id": i, "title": f"E2E {i}", "status": "completed", "updated_at": stamp} for i in ids],
                "all_ids": list(ids), "complete": complete}
    j.post({"hook_event_name": "ExternalOpen", "chats": [], "code": ["session_e2e0002", "session_e2e0003"],
            "extension_version": "e2e"})
    j.post(code("session_e2e0002", "session_e2e0003"))
    j.wait_for("both are listed", lambda r: {"web-session_e2e0002", "web-session_e2e0003"} <= set(r))
    j.post(code("session_e2e0003", complete=False))
    time.sleep(1.5)
    assert "web-session_e2e0002" in j.rows(), "a list that may leave some out took a session away"
    j.post(code("session_e2e0003"))
    j.wait_for("the archived one leaves, the other stays",
               lambda r: "web-session_e2e0002" not in r and "web-session_e2e0003" in r)


def main():
    if not os.access(BINARY, os.X_OK):
        raise SystemExit(f"No Juggle binary at {BINARY}: run `swift build -c release` first")
    tests = [v for k, v in sorted(globals().items()) if k.startswith("test_")]
    failed = 0
    for test in tests:
        j = Juggle(only_working=getattr(test, "only_working", False))
        started = time.time()
        try:
            test(j)
            print(f"PASS {test.__name__} ({time.time() - started:.1f}s)")
        except AssertionError as e:
            failed += 1
            print(f"FAIL {test.__name__}: {e}")
        finally:
            j.stop()
    print(f"{len(tests) - failed}/{len(tests)} end-to-end tests passed")
    sys.exit(1 if failed else 0)


if __name__ == "__main__":
    main()
