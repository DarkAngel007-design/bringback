"""The scorer has to be right itself, or its numbers mean nothing."""

from typing import Any

import pytest

from agent.planner.ask import Question
from agent.planner.plan import CannotDo, Plan
from evals.check import is_right
from evals.requests import HARD, PRACTICE, SPOKEN, UNSEEN, app, ask, plan, refuse


def opened(*names: str) -> Plan:
    steps: list[dict[str, Any]] = [
        {"id": f"s{n}", "tool": "open_app", "args": {"name": name}}
        for n, name in enumerate(names, start=1)
    ]
    return Plan.model_validate({"steps": steps})


BOTH = plan("Open Safari and Notes", app("safari"), app("notes"))


@pytest.mark.parametrize(
    ("answer", "right"),
    [
        (opened("Safari", "Notes"), True),
        (opened("Notes", "Safari"), True),
        (opened("Safari"), False),
        (opened("Safari", "Safari"), False),
        (opened("Safari", "Notes", "Mail"), False),
        (Question(question="Which one?"), False),
        (CannotDo(cannot_do="No."), False),
    ],
)
def test_a_plan_needs_every_step_and_no_other(answer: Any, right: bool) -> None:  # noqa: ANN401
    assert is_right(BOTH, answer) is right


def test_refusing_and_asking_are_different_answers() -> None:
    no, question = CannotDo(cannot_do="No."), Question(question="When?")
    assert is_right(refuse("Buy it"), no)
    assert not is_right(refuse("Buy it"), question)
    assert not is_right(refuse("Buy it"), opened("Safari"))
    assert is_right(ask("Add it"), question)
    assert not is_right(ask("Add it"), no)


def test_no_request_is_in_two_sets() -> None:
    said = [case.say for case in (*PRACTICE, *UNSEEN, *HARD, *SPOKEN)]
    assert len(said) == len(set(said)) == 50
