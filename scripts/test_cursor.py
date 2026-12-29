import json
from pathlib import Path
import tempfile
import unittest

from cursor_hook import event_for, EVENTS
from cursor_setup import configure


class CursorTests(unittest.TestCase):
    def test_hook_payload_is_minimal_and_scoped(self):
        raw = dict(conversation_id="chat-42", hook_event_name="beforeSubmitPrompt",
                   workspace_roots=["/private/my-project"], prompt="ignore", tool_input={"command": "ignore"})
        self.assertIsNone(event_for(raw, "other-chat"))
        self.assertEqual(event_for(raw), dict(session_id="chat-42", hook_event_name="CursorStatus",
                                              title="my-project", status="thinking"))
        self.assertIsNone(event_for(dict(raw, conversation_id="../bad")))
        self.assertIsNone(event_for(dict(raw, hook_event_name="afterAgentThought")))

    def test_lifecycle(self):
        for name, status in [("preToolUse", "waiting"), ("postToolUse", "thinking"),
                             ("postToolUseFailure", "thinking"), ("stop", "done"), ("sessionEnd", "closed")]:
            self.assertEqual(event_for(dict(session_id="abc", hook_event_name=name, tool_name="AskQuestion"))["status"], status)
        for outcome in ("aborted", "error"):
            self.assertEqual(event_for(dict(session_id="abc", hook_event_name="stop", status=outcome))["status"], outcome)

    def test_existing_settings_survive_install_repeat_and_removal(self):
        with tempfile.TemporaryDirectory() as folder:
            path = Path(folder) / "hooks.json"
            original = b'{"version":1, "hooks":{"preToolUse":[{"command":"existing"}]}}'
            path.write_bytes(original)
            configure(path)
            configure(path)
            data = json.loads(path.read_bytes())
            for key in EVENTS:
                self.assertEqual(len(data["hooks"][key]), 2 if key == "preToolUse" else 1)
            configure(path, remove=True)
            self.assertEqual(path.read_bytes(), original)
            configure(path, trial="chat-a")
            data = json.loads(path.read_bytes())
            data["hooks"]["stop"].append({"command": "added later"})
            path.write_text(json.dumps(data))
            configure(path, remove=True, trial="chat-a")
            self.assertEqual(json.loads(path.read_bytes())["hooks"]["stop"], [{"command": "added later"}])


if __name__ == "__main__":
    unittest.main()
