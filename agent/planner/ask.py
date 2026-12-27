"""Turns one sentence into a plan for the Mac and the phone.

The model gets the sentence and the forms in `actions.py`. It has nothing else: no files, no tools
that do anything, no internet. Its answer is a plan, a question or "I can't". Code then checks the
plan and sends it back with the reason if a rule is broken, twice at most.
"""

import datetime as dt

from pydantic import Field
from pydantic_ai import Agent, ModelRetry, RunContext
from pydantic_ai.exceptions import ModelAPIError, UnexpectedModelBehavior
from pydantic_ai.models import Model
from pydantic_ai.settings import ModelSettings

from agent.planner.actions import ACTIONS, CalendarOnPhone, OpenApp, OpenFile, OpenLink
from agent.planner.plan import CannotDo, Plan, check_plan
from agent.planner.planner import PlanError, plan_type
from agent.planner.step import Strict

LONGEST = 2000

INSTRUCTIONS = """\
You plan small jobs on a person's own Mac and Android phone. You get what the person said. Answer
with the steps that do it, using only the tools you are given.

- Do everything the person asked for, and nothing more.
- If the tools cannot do a part of it, answer with cannot_do. Do not do something similar instead.
  No tool deletes, buys, changes settings, or sends anything to another person.
- People rarely know the exact name of a file. Search with the words they used. Do not ask for it.
- Ask a question only if a step is impossible without the answer, such as the day of an event.
- If the person changes their mind in the sentence, only the last wish counts."""


class Question(Strict):
    """Use this only when a step is impossible without something that the person did not say."""

    question: str = Field(min_length=1, max_length=200, pattern=r"\S")


def check_actions(plan: Plan, now: dt.datetime) -> list[str]:
    """Rules about the two devices, on top of those in `check_plan`."""
    problems: list[str] = []
    locked_by = ""
    earlier: dict[str, str] = {}
    for step in plan.steps:
        same = earlier.setdefault(step.model_dump_json(exclude={"id"}), step.id)
        if same != step.id:
            problems.append(f"{step.id} does the same as {same}. Do it once.")
        if locked_by and isinstance(step, OpenApp | OpenLink | OpenFile):
            problems.append(
                f"{step.id} opens something after {locked_by} locks the Mac. Lock last."
            )
        if step.tool == "lock_mac":
            locked_by = step.id
        if isinstance(step, CalendarOnPhone):
            # An entry without a time counts until the end of its day.
            start = dt.datetime.combine(step.args.day, step.args.time or dt.time.max)
            if start.replace(tzinfo=None) < now:
                problems.append(f"{step.id} is in the past. Now it is {_say(now)}.")
    return problems


async def plan_request(words: str, model: Model, now: dt.datetime) -> Plan | Question | CannotDo:
    """Ask the model for a plan. A plan that is returned has passed every check.

    `now` is the time on the person's clock, without a time zone.
    """
    if not words.strip():
        raise PlanError("Say what should happen.")
    if len(words) > LONGEST:
        raise PlanError(f"That is too long. Use up to {LONGEST} characters.")

    planner = Agent(
        model,
        output_type=[plan_type(ACTIONS), Question, CannotDo],
        instructions=f"{INSTRUCTIONS}\n\n{_calendar(now)}",
        # Without thinking, Qwen said that it had no tool for things it has a tool for.
        model_settings=ModelSettings(thinking=True, max_tokens=3000, timeout=120),
        retries=2,
    )

    @planner.output_validator
    def is_allowed(context: RunContext[None], answer: Strict) -> Strict:
        if isinstance(answer, Question | CannotDo):
            return answer
        plan = Plan.model_validate(answer.model_dump())
        if problems := [*check_plan(plan, set()), *check_actions(plan, now)]:
            raise ModelRetry("\n".join(problems))
        return plan

    try:
        answer = (await planner.run(words)).output
    except ModelAPIError as error:
        raise PlanError("The model did not answer. Check that Ollama is open.") from error
    except UnexpectedModelBehavior as error:
        raise PlanError("No sensible plan came out. Try saying it in other words.") from error
    if not isinstance(answer, Plan | Question | CannotDo):
        raise PlanError("No sensible plan came out. Try saying it in other words.")
    return answer


def _say(now: dt.datetime) -> str:
    return now.strftime("%A, %Y-%m-%d, %H:%M")


def _calendar(now: dt.datetime) -> str:
    """The next two weeks as a list. Without it, Qwen made a Monday out of "on Tuesday"."""
    days = [now.date() + dt.timedelta(days=number) for number in range(1, 15)]
    listed = "\n".join(f"- {day:%A}: {day}" for day in days)
    return f"Now it is {_say(now)}. The days after today:\n{listed}"
