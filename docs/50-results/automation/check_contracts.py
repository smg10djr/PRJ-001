"""Read-only regression examples for AUTO-01 V1.2. Requires jsonschema."""
import json
from pathlib import Path
from jsonschema import Draft202012Validator

def load(name):
    return json.loads((Path(__file__).parent / "contracts" / name).read_text(encoding="utf-8"))

def check(name, good, bad):
    schema = load(name + ".schema.json")
    Draft202012Validator.check_schema(schema)
    validator = Draft202012Validator(schema)
    validator.validate(good)
    for index, item in enumerate(bad, 1):
        if validator.is_valid(item):
            raise AssertionError(f"{name} invalid fixture {index} was accepted")
    print(name, len(bad) + 1, "passed")

if __name__ == "__main__":
    for name, good in [
        ("claude", dict(outcome="CHANGED", summary="시험 추가", question_or_reason=None, finding_id=None)),
        ("codex", dict(outcome="REVIEWED", summary="검토 완료", findings=[])),
    ]:
        check(name, good, [dict(good, command="merge"),
                           {k:v for k,v in good.items() if k != "summary"},
                           dict(good, outcome="APPROVE")])
    task = load("task.example.json")
    changes = [dict(allow_test_delete=True), dict(budget_usd=None), dict(allow_migration=True),
               dict(max_fixes=4), dict(allow_modify=["x"])]
    check("task", task, [dict(task, scope_json={**task["scope_json"], **c}) for c in changes])
