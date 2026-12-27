"""Ask the agent to do something with files.

    uv run python -m agent run photo1.jpg photo2.jpg "make notes"
    uv run python -m agent run a-folder-of-photos "make notes"

It shows a plan first, and does nothing until you say yes. Your files are never changed.

Or ask for something on the Mac and the phone. For now it only shows the plan, and does nothing.

    uv run python -m agent ask "put the fee receipt on my phone and lock the Mac"
    uv run python -m agent ask --claude "..."    with Claude instead of Qwen
    uv run python -m agent ask --both "..."      with both, to compare

With Claude, your words go to Anthropic. With Qwen, they stay on this Mac.
"""

import asyncio
import datetime as dt
import shutil
import sys
import tempfile
import time
from collections.abc import Callable, Mapping, Sequence
from pathlib import Path

from pydantic_ai.models import Model

from agent.claude_code import ClaudeCode
from agent.files import JobFile, collect, free_name
from agent.model import local_model
from agent.planner.ask import NotForMe, Question, plan_request
from agent.planner.describe import describe, unused
from agent.planner.plan import CannotDo
from agent.planner.planner import make_plan
from agent.runner.run import RUN, Job, run
from agent.tools.helper import ToolError


async def do(
    instruction: str,
    files: Sequence[JobFile],
    target: Path,
    model: Model,
    ask: Callable[[str], str] = input,
) -> list[Path]:
    """Plan, ask, run, and copy the results into `target`. Returns the new files."""
    print("Making a plan...", flush=True)
    plan = await make_plan(instruction, files, RUN.keys(), model)
    if isinstance(plan, CannotDo):
        print(f"I can't do that: {plan.cannot_do}")
        return []

    print("\nThis is the plan:")
    sentences = describe(plan, files)
    for number, sentence in enumerate(sentences, start=1):
        print(f"  {number}. {sentence}")
    if left := unused(plan, files):
        print(f"Not used: {', '.join(left)}")
    print("Everything happens on this Mac.")
    if ask("Go ahead? [y/N] ").strip().lower() not in {"y", "yes"}:
        print("Nothing was done.")
        return []

    with tempfile.TemporaryDirectory(prefix="bringback-") as folder:
        job = Job(files=files, folder=Path(folder), model=model)
        made = await run(plan, job, lambda number: print(f"{sentences[number]}...", flush=True))
        results = []
        for file in made:
            results.append(free_name(target, file.name))
            shutil.copyfile(file, results[-1])
    for remark in job.remarks:
        print(remark)
    for file in results:
        print(f"Done: {file}")
    return results


async def show(words: str, models: Mapping[str, Model], now: dt.datetime) -> None:
    """Show what each model would do. Nothing runs."""
    for name, model in models.items():
        start = time.monotonic()
        print(f"{name} is planning...", flush=True)
        try:
            answer = await plan_request(words, model, now)
        except ToolError as error:
            print(f"  {error}\n")
            continue
        match answer:
            case Question():
                print(f"  It asks: {answer.question}")
            case CannotDo():
                print(f"  It can't do that: {answer.cannot_do}")
            case NotForMe():
                print("  That was not meant for the agent.")
            case _:
                for number, sentence in enumerate(describe(answer, []), start=1):
                    print(f"  {number}. {sentence}")
        print(f"  ({time.monotonic() - start:.1f} seconds)\n")


async def start(arguments: Sequence[str]) -> None:
    qwen, claude = "Qwen, on this Mac,", "Claude, at Anthropic,"
    match arguments:
        case ["run", *names, instruction] if names:
            await do(instruction, collect(names), Path.cwd(), local_model())
        case ["ask", words] if not words.startswith("--"):
            await show(words, {qwen: local_model()}, dt.datetime.now())
        case ["ask", "--claude", words]:
            await show(words, {claude: ClaudeCode()}, dt.datetime.now())
        case ["ask", "--both", words]:
            both = {qwen: local_model(), claude: ClaudeCode()}
            await show(words, both, dt.datetime.now())
        case _:
            raise SystemExit(__doc__)


def main() -> None:
    try:
        asyncio.run(start(sys.argv[1:]))
    except FileNotFoundError as error:
        raise SystemExit(f"There is no file called {error.args[0]}.") from None
    except ToolError as error:
        raise SystemExit(str(error)) from None
    except (KeyboardInterrupt, EOFError):
        raise SystemExit("\nStopped.") from None


if __name__ == "__main__":
    main()
