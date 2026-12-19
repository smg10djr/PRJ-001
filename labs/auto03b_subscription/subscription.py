"""Local personal CLI adapter. No key login, fallback, billing changes or automatic retries."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile

from jsonschema import Draft202012Validator, ValidationError

CONTRACTS = Path(__file__).resolve().parent / "contracts"
PROVIDERS = ("claude", "codex")


def result(state, reason, output=None):
    return dict(state=state, reason=reason, billing_mode="SUBSCRIPTION",
                cost_usd=None, cost_kind="NOT_APPLICABLE", output=output)


def validate(name, value):
    schema = json.loads((CONTRACTS / (name + ".schema.json")).read_text(encoding="utf-8"))
    Draft202012Validator(schema).validate(value)


def command(args, prompt=None, timeout=15):
    exe = shutil.which(args[0])
    if not exe or Path(exe).suffix.lower() in (".bat", ".cmd"):
        raise OSError("native CLI required")
    return subprocess.run([exe, *args[1:]], input=prompt, capture_output=True,
                          encoding="utf-8", errors="replace", timeout=timeout, shell=False)


def preflight(agent, env, run):
    if agent not in PROVIDERS:
        return False
    for key, val in env.items():
        name = key.upper()
        if val and (name.startswith(("ANTHROPIC_", "OPENAI_", "AZURE_OPENAI_", "CLAUDE_CODE_USE_"))
                    or name in {"CODEX_API_KEY", "CODEX_ACCESS_TOKEN", "CLAUDE_CODE_OAUTH_TOKEN",
                                "CLAUDE_CODE_SIMPLE", "GITHUB_ACTIONS", "CI", "CODEX_CI_API_KEY"}):
            return False
    try:
        if agent == "claude":
            p = run(["claude", "auth", "status"])
            info = json.loads(p.stdout)
            return (p.returncode == 0 and isinstance(info, dict)
                    and info.get("loggedIn") is True and info.get("authMethod") == "claude.ai"
                    and info.get("apiProvider") == "firstParty"
                    and info.get("subscriptionType") in ("pro", "max", "ultra")
                    and not info.get("apiKeySource"))
        p = run(["codex", "login", "status"])
        return p.returncode == 0 and (p.stdout + p.stderr).strip() == "Logged in using ChatGPT"
    except (ValueError, OSError, subprocess.TimeoutExpired):
        return False


def invoke(agent, task, prompt, *, controls_confirmed=False, run=command):
    """One attempt. Caller verifies approval, workspace isolation and account controls each time."""
    if agent not in PROVIDERS:
        return result("BLOCKED", "PROVIDER")
    try:
        validate("task", task)
        if controls_confirmed is not True:
            return result("PAUSED", "CHECK_ACCOUNT_CONTROLS")
        if not preflight(agent, os.environ, run):
            return result("PAUSED", "AUTH_OR_ENV")
        timeout = min(1800, task["scope_json"]["timeout_minutes"] * 60)
        schema = CONTRACTS / (agent + ".schema.json")
        with tempfile.TemporaryDirectory() as tmp:
            out = Path(tmp) / "last.json"
            if agent == "claude":
                args = ["claude", "-p", "--output-format", "json", "--json-schema",
                        schema.read_text(encoding="utf-8"), "--settings",
                        '{"forceLoginMethod":"claudeai"}', "--strict-mcp-config",
                        "--mcp-config", '{"mcpServers":{}}', "--tools", "Read,Glob,Grep,Edit,Write"]
            else:
                args = ["codex", "exec", "--ignore-user-config", "--ephemeral",
                        "-c", 'forced_login_method="chatgpt"', "-c", 'model_provider="openai"',
                        "--sandbox", "read-only", "--output-schema", str(schema),
                        "--output-last-message", str(out), "-"]
            p = run(args, prompt, timeout)
            if p.returncode:
                return result("PAUSED", "LIMIT_OR_CLI_ERROR")
            if agent == "claude":
                envelope = json.loads(p.stdout)
                if not isinstance(envelope, dict) or envelope.get("is_error") is not False:
                    return result("PAUSED", "LIMIT_OR_CLI_ERROR")
                output = envelope["structured_output"]
            else:
                output = json.loads(out.read_text(encoding="utf-8"))
            validate(agent, output)
            if output["outcome"] == "INCOMPLETE":
                return result("PAUSED", "INCOMPLETE")
            return result("OUTPUT_READY", "NEEDS_POLICY_CHECK", output)
    except (ValidationError, ValueError, KeyError, TypeError):
        return result("BLOCKED", "INVALID_CONTRACT")
    except (OSError, subprocess.TimeoutExpired):
        return result("PAUSED", "UNCONFIRMED_CALL")


if __name__ == "__main__":
    # No prompt is submitted in diagnostic mode. Do not print identity or credentials.
    for name in PROVIDERS:
        print(name, "LOGIN_MATCH" if preflight(name, os.environ, command) else "CHECK_REQUIRED")
    print("Diagnostics only. Billing controls and remaining quota are not verified.")
