import json
import os
from pathlib import Path
from subprocess import CompletedProcess, TimeoutExpired
import unittest
from unittest.mock import patch

from subscription import CONTRACTS, invoke


class TestSubscription(unittest.TestCase):
    def setUp(self):
        clean = patch.dict(os.environ, {}, clear=True)
        clean.start()
        self.addCleanup(clean.stop)
        self.task = json.loads((CONTRACTS / "task.example.json").read_text())
        self.calls = []
        self.auth = dict(loggedIn=True, authMethod="claude.ai", apiProvider="firstParty",
                         subscriptionType="pro")
        self.codex_status = "Logged in using ChatGPT"
        self.error = False
        self.rc = 0
        self.timeout = False

    def mock(self, args, prompt=None, timeout=None):
        self.calls.append(args)
        if prompt is None:
            return CompletedProcess(args, 0, json.dumps(self.auth) if args[0]=="claude" else "",
                                    self.codex_status if args[0]=="codex" else "")
        if self.timeout:
            raise TimeoutExpired(args,timeout)
        if args[0]=="claude":
            data = dict(outcome="CHANGED", summary="ok", question_or_reason=None, finding_id=None)
            return CompletedProcess(args, self.rc, json.dumps(
                dict(is_error=self.error, structured_output=data)), "")
        Path(args[args.index("--output-last-message")+1]).write_text(
            json.dumps(dict(outcome="REVIEWED", summary="ok", findings=[])))
        return CompletedProcess(args, self.rc, "", "")

    def call(self, provider="claude", confirmed=True):
        return invoke(provider, self.task, "test", controls_confirmed=confirmed, run=self.mock)

    def test_claude(self):
        out = self.call()
        self.assertEqual(out["state"],"OUTPUT_READY")
        self.assertIsNone(out["cost_usd"])
        self.assertNotIn("--bare",self.calls[-1])

    def test_codex(self):
        self.assertEqual(self.call("codex")["state"],"OUTPUT_READY")
        self.assertIn('forced_login_method="chatgpt"',self.calls[-1])
        self.assertIn("read-only",self.calls[-1])

    def test_unconfirmed(self):
        self.assertEqual(self.call(confirmed=False)["state"],"PAUSED")
        self.assertFalse(self.calls)

    def test_api_env(self):
        for name in ["ANTHROPIC_API_KEY","OPENAI_API_KEY","CODEX_API_KEY","ANTHROPIC_AUTH_TOKEN",
                     "CLAUDE_CODE_USE_BEDROCK","GITHUB_ACTIONS"]:
            with patch.dict(os.environ,{name:"mock"}):
                self.assertEqual(self.call()["state"],"PAUSED")
        self.assertFalse(self.calls)

    def test_console(self):
        self.auth["authMethod"]="api_key"
        self.assertEqual(self.call()["state"],"PAUSED")
        self.assertEqual(len(self.calls),1)

    def test_codex_key(self):
        self.codex_status="Logged in using an API key"
        self.assertEqual(self.call("codex")["state"],"PAUSED")
        self.assertEqual(len(self.calls),1)

    def test_bad_scope(self):
        for key,val in dict(billing_mode="API",budget_usd=1,allow_api_fallback=True,on_limit="RETRY").items():
            with patch.dict(self.task["scope_json"],{key:val}):
                self.assertEqual(self.call()["state"],"BLOCKED")
        self.assertFalse(self.calls)

    def test_old_task(self):
        self.task["policy_version"]="1.2"
        self.assertEqual(self.call()["state"],"BLOCKED")
        self.assertFalse(self.calls)

    def test_claude_limit(self):
        self.error=True
        self.assertEqual(self.call()["state"],"PAUSED")
        self.assertEqual(len(self.calls),2)

    def test_codex_limit(self):
        self.rc=1
        self.assertEqual(self.call("codex")["state"],"PAUSED")
        self.assertEqual(len(self.calls),2)

    def test_timeout(self):
        self.timeout=True
        self.assertEqual(self.call()["state"],"PAUSED")
        self.assertEqual(len(self.calls),2)

    def test_unknown_plan(self):
        del self.auth["subscriptionType"]
        self.assertEqual(self.call()["state"],"PAUSED")
        self.assertEqual(len(self.calls),1)


if __name__ == "__main__":
    unittest.main(verbosity=2)
