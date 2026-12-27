"""Claude Code as a model, with a pretend `claude` program in its place."""

import asyncio
import datetime as dt
import json
import sys
from pathlib import Path
from typing import Any

import pytest

from agent.claude_code import ClaudeCode
from agent.planner.ask import plan_request
from agent.planner.plan import Plan
from agent.tools.helper import ToolError

NOW = dt.datetime(2026, 12, 27, 19, 0)
LOCK = {"id": "s1", "tool": "lock_mac", "args": {}}
FIND = {"id": "s1", "tool": "find_file", "args": {"words": "booking"}}

PROGRAM = """#!{python}
import json, os, pathlib, sys
here = pathlib.Path(__file__).parent
calls = here / "calls.json"
seen = json.loads(calls.read_text()) if calls.exists() else []
seen.append({{"command": sys.argv[1:], "words": sys.stdin.read(), "names": sorted(os.environ),
             "folder": os.listdir(".")}})
calls.write_text(json.dumps(seen))
answers = json.loads((here / "answers.json").read_text())
print(answers[len(seen) - 1])
"""


class Pretend:
    def __init__(self, folder: Path) -> None:
        self._folder = folder

    def will_say(self, *answers: dict[str, Any] | str) -> None:
        said = [a if isinstance(a, str) else json.dumps(a) for a in answers]
        (self._folder / "answers.json").write_text(json.dumps(said))

    @property
    def calls(self) -> list[dict[str, Any]]:
        return json.loads((self._folder / "calls.json").read_text())


@pytest.fixture
def claude(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Pretend:
    program = tmp_path / "claude"
    program.write_text(PROGRAM.format(python=sys.executable))
    program.chmod(0o755)
    monkeypatch.setenv("PATH", str(tmp_path))
    monkeypatch.setenv("ANTHROPIC_API_KEY", "a-key-that-would-be-billed")
    return Pretend(tmp_path)


def plan_with(*steps: dict[str, Any]) -> dict[str, Any]:
    answer = {"kind": "final_result_Plan", "value": {"steps": list(steps)}}
    return {"structured_output": {"answer": answer}, "total_cost_usd": 0.01}


def ask(model: ClaudeCode) -> object:
    return asyncio.run(plan_request("lock it", model, NOW))


def test_it_plans_without_any_tool_or_setting_of_this_mac(claude: Pretend) -> None:
    claude.will_say(plan_with(LOCK))
    model = ClaudeCode()
    assert ask(model) == Plan.model_validate({"steps": [LOCK]})
    assert model.dollars == pytest.approx(0.01)

    call = claude.calls[0]
    command = call["command"]
    assert command[command.index("--tools") + 1] == ""
    assert {"--safe-mode", "--strict-mcp-config", "--no-session-persistence"} <= {*command}
    assert "ANTHROPIC_API_KEY" not in call["names"], "that would be billed"
    assert call["folder"] == []
    assert call["words"] == "lock it"
    assert "lock it" not in command, "other programs can read the command"


def test_the_form_holds_every_kind_of_answer_in_plain_json_schema(claude: Pretend) -> None:
    claude.will_say(plan_with(LOCK))
    ask(ClaudeCode())
    command = claude.calls[0]["command"]
    form = command[command.index("--json-schema") + 1]
    kinds = json.loads(form)["properties"]["answer"]["anyOf"]
    assert [kind["properties"]["kind"]["const"] for kind in kinds] == [
        "final_result_Plan",
        "final_result_Question",
        "final_result_CannotDo",
        "final_result_NotForMe",
    ]
    assert '"discriminator"' not in form


def test_a_bad_plan_goes_back_with_the_reason(claude: Pretend) -> None:
    claude.will_say(plan_with(FIND), plan_with(LOCK))
    assert isinstance(ask(ClaudeCode()), Plan)
    second = claude.calls[1]["words"]
    assert "lock it" in second
    assert "find_file" in second
    assert "Nothing uses the result of s1" in second


@pytest.mark.parametrize(
    ("answer", "message"),
    [
        ({"is_error": True, "result": "Please run /login"}, "Please run /login"),
        ({"result": "Sure!"}, "no answer that fits"),
        ("Segmentation fault", "stopped unexpectedly"),
        ("[]", "went wrong"),
    ],
)
def test_trouble_is_a_clear_error(
    claude: Pretend, answer: dict[str, Any] | str, message: str
) -> None:
    claude.will_say(answer)
    with pytest.raises(ToolError, match=message):
        ask(ClaudeCode())


def test_a_missing_program_is_a_clear_error(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setenv("PATH", str(tmp_path))
    with pytest.raises(ToolError, match="not installed"):
        ask(ClaudeCode())
