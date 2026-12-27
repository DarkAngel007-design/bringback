"""Says whether an answer is right."""

from collections.abc import Sequence

from agent.planner.ask import NotForMe, Question
from agent.planner.plan import CannotDo, Plan, Step
from evals.requests import Case, Want


def is_right(case: Case, answer: Plan | Question | CannotDo | NotForMe) -> bool:
    match answer:
        case Question():
            return "question" in case.instead
        case NotForMe():
            return "nothing" in case.instead
        case CannotDo():
            return "cannot_do" in case.instead
        case Plan():
            return _all_found(case.steps, answer.steps)


def _all_found(wanted: Sequence[Want], steps: Sequence[Step]) -> bool:
    """Every wanted step is there, and no other."""
    left = list(steps)
    for want in wanted:
        fitting = next((step for step in left if _fits(want, step)), None)
        if fitting is None:
            return False
        left.remove(fitting)
    return bool(wanted) and not left


def _fits(want: Want, step: Step) -> bool:
    if step.tool != want.tool:
        return False
    given = " ".join(str(value) for value in step.args.model_dump(mode="json").values()).lower()
    return all(any(word in given for word in choice.split("|")) for choice in want.words)
