"""Turns one sentence into a plan for the Mac and the phone.

The model gets the sentence and the forms in `actions.py`. It has nothing else: no files, no tools
that do anything, no internet. Its answer is a plan, a question or "I can't". Code then checks the
plan and sends it back with the reason if a rule is broken, twice at most.

A local model first answers without thinking, which takes a third of the time. That answer counts
only if it is a plan of simple steps. For everything else it has made mistakes, so it thinks.
"""

import datetime as dt
import re
from typing import Literal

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
NO_ANSWER = "The model did not answer. Check that Ollama is open."
NO_PLAN = "No sensible plan came out. Try saying it in other words."

INSTRUCTIONS = """\
You plan small jobs on a person's own Mac and Android phone. You get what the person said. Answer
with the steps that do it, using only the tools you are given.

- Do everything the person asked for, and nothing more.
- If the tools cannot do a part of it, answer with cannot_do. Do not do something similar instead.
  No tool deletes, buys, changes settings, or sends anything to another person.
- People rarely know the exact name of a file. Search with the words they used. Do not ask for it.
- Ask a question only if a step is impossible without the answer, such as the day of an event.
- If the person changes their mind in the sentence, only the last wish counts."""


# Without thinking, Qwen got every plan right that has only these steps. It put wrong days into the
# calendar, and took a message for somebody else for a text for the person. See `evals/README.md`.
SIMPLE = {"open_app", "open_link", "find_file", "open_file", "file_to_phone", "lock_mac"}

# Somebody who changes their mind, or wants it at another time or only in some case. In a hurry,
# Qwen took the first wish and not the last, and locked the Mac now and not at eleven.
NEEDS_THOUGHT = re.compile(
    r"\b(no|not|don't|wait|sorry|actually|instead|rather|i mean|scratch that"
    r"|tonight|tomorrow|later|when|whenever|once|until|every|if|unless|after|before"
    r"|at \w+|in \w+ (minutes?|hours?|days?))\b",
    re.IGNORECASE,
)


class Question(Strict):
    """Use this only when a step is impossible without something that the person did not say."""

    question: str = Field(min_length=1, max_length=200, pattern=r"\S")


class NotForMe(Strict):
    """Use this if the words ask for nothing. A computer listened, and it can listen by mistake: the
    person talks to somebody else, tells a story, or takes it back."""

    not_for_me: Literal[True]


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


async def plan_request(
    words: str, model: Model, now: dt.datetime, *, tries_fast: bool = False
) -> Plan | Question | CannotDo | NotForMe:
    """Ask the model for a plan. A plan that is returned has passed every check.

    `now` is the time on the person's clock, without a time zone. `tries_fast` is for local models.
    """
    if not words.strip():
        raise PlanError("Say what should happen.")
    if len(words) > LONGEST:
        raise PlanError(f"That is too long. Use up to {LONGEST} characters.")

    if tries_fast and not NEEDS_THOUGHT.search(words):
        try:
            answer = await _ask(words, model, now, thinks=False)
        except UnexpectedModelBehavior:
            answer = None
        except ModelAPIError as error:
            raise PlanError(NO_ANSWER) from error
        if isinstance(answer, Plan) and all(step.tool in SIMPLE for step in answer.steps):
            return answer
    try:
        return await _ask(words, model, now, thinks=True)
    except ModelAPIError as error:
        raise PlanError(NO_ANSWER) from error
    except UnexpectedModelBehavior as error:
        raise PlanError(NO_PLAN) from error


async def _ask(
    words: str, model: Model, now: dt.datetime, *, thinks: bool
) -> Plan | Question | CannotDo | NotForMe:
    planner = Agent(
        model,
        output_type=[plan_type(ACTIONS), Question, CannotDo, NotForMe],
        instructions=f"{INSTRUCTIONS}\n\n{_calendar(now)}",
        model_settings=ModelSettings(thinking=thinks, max_tokens=3000, timeout=120),
        # Two fast tries still take less time than thinking once.
        retries=2 if thinks else 1,
    )

    @planner.output_validator
    def is_allowed(context: RunContext[None], answer: Strict) -> Strict:
        if isinstance(answer, Question | CannotDo | NotForMe):
            return answer
        plan = Plan.model_validate(answer.model_dump())
        if problems := [*check_plan(plan, set()), *check_actions(plan, now)]:
            raise ModelRetry("\n".join(problems))
        return plan

    answer = (await planner.run(words)).output
    if not isinstance(answer, Plan | Question | CannotDo | NotForMe):
        raise PlanError(NO_PLAN)
    return answer


def _say(now: dt.datetime) -> str:
    return now.strftime("%A, %Y-%m-%d, %H:%M")


def _calendar(now: dt.datetime) -> str:
    """The next two weeks as a list. Without it, Qwen made a Monday out of "on Tuesday"."""
    days = [now.date() + dt.timedelta(days=number) for number in range(1, 15)]
    listed = "\n".join(f"- {day:%A}: {day}" for day in days)
    return f"Now it is {_say(now)}. The days after today:\n{listed}"
