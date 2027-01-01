"""Give the test requests to a model and count the right plans. Nothing is carried out.

    uv run python -m evals practice qwen
    uv run python -m evals hard qwen opus

There are six sets: practice, unseen, hard, spoken, mistake and everyday. See `requests.py`.
The models are qwen, on this Mac, and opus, sonnet and haiku through your own Claude Code. The
result is shown here and saved in `evals/results`.
"""

import asyncio
import datetime as dt
import json
import statistics
import sys
import time
from dataclasses import asdict, dataclass
from pathlib import Path

from agent.claude_code import HAIKU, OPUS, SONNET, ClaudeCode
from agent.model import local_model
from agent.planner.ask import NotForMe, Question, plan_request
from agent.planner.describe import describe
from agent.planner.plan import CannotDo, Plan
from agent.tools.helper import ToolError
from evals.check import is_right
from evals.requests import BY_MISTAKE, EVERYDAY, HARD, NOW, PRACTICE, SPOKEN, UNSEEN, Case

SETS = {
    "practice": PRACTICE,
    "unseen": UNSEEN,
    "hard": HARD,
    "spoken": SPOKEN,
    "mistake": BY_MISTAKE,
    "everyday": EVERYDAY,
}
CLAUDES = {"opus": OPUS, "sonnet": SONNET, "haiku": HAIKU}
RESULTS = Path(__file__).parent / "results"


@dataclass(frozen=True)
class Outcome:
    say: str
    right: bool
    seconds: float
    # What it would have cost with an API key. Nothing for a local model.
    dollars: float
    answer: list[str]


async def try_one(case: Case, name: str) -> Outcome:
    model = ClaudeCode(CLAUDES[name]) if name in CLAUDES else local_model()
    start = time.monotonic()
    right = False
    try:
        answer = await plan_request(case.say, model, NOW, tries_fast=name not in CLAUDES)
        right = is_right(case, answer)
        said = _say(answer)
    except ToolError as error:
        said = [f"No answer: {error}"]
    seconds = round(time.monotonic() - start, 1)
    dollars = model.dollars if isinstance(model, ClaudeCode) else 0.0
    return Outcome(case.say, right, seconds, dollars, said)


def _say(answer: Plan | Question | CannotDo | NotForMe) -> list[str]:
    match answer:
        case Question():
            return [f"It asks: {answer.question}"]
        case NotForMe():
            return ["It says nothing"]
        case CannotDo():
            return [f"It can't: {answer.cannot_do}"]
        case Plan():
            return describe(answer, [])


async def try_all(which: str, name: str) -> list[Outcome]:
    # One at a time on this Mac, or they would slow each other down and spoil the times.
    room = asyncio.Semaphore(4 if name in CLAUDES else 1)

    async def one(case: Case) -> Outcome:
        async with room:
            outcome = await try_one(case, name)
        sign = "right" if outcome.right else "WRONG"
        print(f"{name:7}{sign}  {outcome.seconds:5.1f} s  {case.say}", flush=True)
        if not outcome.right:
            print("".join(f"{'':15}{line}\n" for line in outcome.answer), end="", flush=True)
        return outcome

    return list(await asyncio.gather(*(one(case) for case in SETS[which])))


async def main(which: str, names: list[str]) -> None:
    lines = []
    for name in names:
        outcomes = await try_all(which, name)
        RESULTS.mkdir(exist_ok=True)
        file = RESULTS / f"{dt.date.today()}-{which}-{name}.json"
        content = [asdict(outcome) for outcome in outcomes]
        file.write_text(json.dumps(content, indent=2, ensure_ascii=False) + "\n")
        right = sum(outcome.right for outcome in outcomes)
        middle = statistics.median(outcome.seconds for outcome in outcomes)
        slowest = max(outcome.seconds for outcome in outcomes)
        dollars = sum(outcome.dollars for outcome in outcomes) / len(outcomes)
        lines.append(
            f"{name:8}{right:3} of {len(outcomes):<4}{middle:6.1f} s{slowest:9.1f} s"
            + (f"{dollars:11.4f} $" if name in CLAUDES else "       free")
        )
    print(f"\n{'':8}{'right':>9}{'middle':>8}{'slowest':>11}{'each':>12}")
    print("\n".join(lines))


if __name__ == "__main__":
    match sys.argv[1:]:
        case [which, *names] if which in SETS and names and {*names} <= {"qwen", *CLAUDES}:
            asyncio.run(main(which, names))
        case _:
            raise SystemExit(__doc__)
