"""The agent as a program that the Mac app starts and talks to.

    python -m agent.service

Every line of standard input is one request, and every line of standard output is one answer, both
as JSON. The examples in `protocol/examples/agent.json` show each kind. The app keeps all state. It
sends back the plan that the person approved, word for word, and this program checks it once more.

It ends when the app closes its standard input, so it never outlives the app.
"""

import asyncio
import datetime as dt
import os
import sys
from collections.abc import AsyncIterator, Callable
from pathlib import Path
from typing import Annotated, Literal, TextIO

from pydantic import BaseModel, ConfigDict, Field, TypeAdapter, ValidationError
from pydantic_ai.exceptions import ModelAPIError
from pydantic_ai.models import Model

from agent.files import JobFile, collect
from agent.model import selected_model, warm_up
from agent.planner.ask import NotForMe, Question, plan_request
from agent.planner.describe import describe, unused
from agent.planner.plan import CannotDo, Plan, check_plan
from agent.planner.planner import check_photos, make_plan
from agent.runner.run import RUN, Job, run
from agent.tools.helper import ToolError

JobId = Annotated[str, Field(pattern=r"^job_[0-9A-Za-z_-]{1,60}$")]


class Message(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True)

    job_id: JobId


# From the app


class PlanRequest(Message):
    type: Literal["plan"]
    instruction: str
    files: tuple[Path, ...]


class AskRequest(Message):
    """What the person said, without any files. It is only planned, and nothing runs yet."""

    type: Literal["ask"]
    words: str


class WarmRequest(Message):
    """The person is about to ask for something, so the model should be ready. It has no answer."""

    type: Literal["warm"]


class RunRequest(Message):
    """`files` must be the same as when the plan was made. New files go into `folder`."""

    type: Literal["run"]
    plan: Plan
    files: tuple[Path, ...]
    folder: Path


class CancelRequest(Message):
    type: Literal["cancel"]


type Request = Annotated[
    PlanRequest | AskRequest | WarmRequest | RunRequest | CancelRequest,
    Field(discriminator="type"),
]


# To the app


class Planned(Message):
    """`sentences` has one for each step, and is what the person reads before saying yes."""

    type: Literal["planned"] = "planned"
    plan: Plan
    sentences: tuple[str, ...]
    unused: tuple[str, ...]


class Declined(Message):
    type: Literal["cannot_do"] = "cannot_do"
    reason: str


class Asked(Message):
    """The plan needs an answer first. The app then asks again, with everything that was said."""

    type: Literal["question"] = "question"
    question: str


class Nothing(Message):
    """The words were not meant for the agent, so nothing should be shown."""

    type: Literal["nothing"] = "nothing"


class Started(Message):
    """The step with this number has started, counted from 0."""

    type: Literal["step"] = "step"
    number: int


class Done(Message):
    type: Literal["done"] = "done"
    files: tuple[Path, ...]
    remarks: tuple[str, ...]


class Failed(Message):
    type: Literal["failed"] = "failed"
    message: str


type Answer = Planned | Declined | Asked | Nothing | Started | Done | Failed

REQUEST: TypeAdapter[PlanRequest | AskRequest | WarmRequest | RunRequest | CancelRequest] = (
    TypeAdapter(Request)
)
ANSWER: TypeAdapter[Answer] = TypeAdapter(Annotated[Answer, Field(discriminator="type")])


class Service:
    def __init__(self, model: Model, send: Callable[[Answer], None]) -> None:
        self._model = model
        self._send = send
        self._jobs: dict[str, asyncio.Task[None]] = {}

    async def serve(self, lines: AsyncIterator[str]) -> None:
        async for line in lines:
            try:
                request = REQUEST.validate_json(line)
            except ValidationError as error:
                # Only the app writes here, so this is a mistake in our own code.
                print(f"Did not understand a request: {error}", file=sys.stderr, flush=True)
                continue
            if earlier := self._jobs.pop(request.job_id, None):
                earlier.cancel()
            if isinstance(request, WarmRequest):
                self._jobs[request.job_id] = asyncio.create_task(self._warm())
            elif not isinstance(request, CancelRequest):
                self._jobs[request.job_id] = asyncio.create_task(self._answer(request))
        for job in self._jobs.values():
            job.cancel()

    async def _warm(self) -> None:
        try:
            await asyncio.to_thread(warm_up)
        except (OSError, ModelAPIError) as error:
            # The question itself comes next, and tells the person what is wrong.
            print(f"Could not warm up: {type(error).__name__}", file=sys.stderr, flush=True)

    async def _answer(self, request: PlanRequest | AskRequest | RunRequest) -> None:
        job_id = request.job_id
        try:
            if isinstance(request, AskRequest):
                self._send(await self._ask(request))
                return
            files = collect([str(path) for path in request.files])
            if isinstance(request, PlanRequest):
                self._send(await self._plan(request, files))
            else:
                self._send(await self._run(request, files))
        except ToolError as error:
            self._send(Failed(job_id=job_id, message=str(error)))
        except FileNotFoundError as error:
            name = Path(str(error.args[0])).name
            self._send(Failed(job_id=job_id, message=f"“{name}” is not there any more."))
        except Exception as error:
            print(f"{job_id} failed: {type(error).__name__}", file=sys.stderr, flush=True)
            self._send(Failed(job_id=job_id, message="Something went wrong in the agent."))

    async def _plan(self, request: PlanRequest, files: list[JobFile]) -> Answer:
        plan = await make_plan(request.instruction, files, RUN.keys(), self._model)
        if isinstance(plan, CannotDo):
            return Declined(job_id=request.job_id, reason=plan.cannot_do)
        return Planned(
            job_id=request.job_id,
            plan=plan,
            sentences=tuple(describe(plan, files)),
            unused=tuple(unused(plan, files)),
        )

    async def _ask(self, request: AskRequest) -> Answer:
        plan = await plan_request(
            request.words,
            self._model,
            dt.datetime.now(),
            tries_fast=os.getenv("BRINGBACK_PROVIDER", "local") == "local",
        )
        if isinstance(plan, CannotDo):
            return Declined(job_id=request.job_id, reason=plan.cannot_do)
        if isinstance(plan, NotForMe):
            return Nothing(job_id=request.job_id)
        if isinstance(plan, Question):
            return Asked(job_id=request.job_id, question=plan.question)
        return Planned(
            job_id=request.job_id, plan=plan, sentences=tuple(describe(plan, [])), unused=()
        )

    async def _run(self, request: RunRequest, files: list[JobFile]) -> Answer:
        # The plan was checked when it was made. A program that acts on files checks again.
        problems = [*check_plan(request.plan, {f.id for f in files})]
        problems += check_photos(request.plan, files)
        problems += [f"There is no {s.tool}." for s in request.plan.steps if s.tool not in RUN]
        if problems:
            raise ToolError("This plan no longer fits the files.")
        job = Job(files=files, folder=request.folder, model=self._model)

        def started(number: int) -> None:
            self._send(Started(job_id=request.job_id, number=number))

        made = await run(request.plan, job, started)
        return Done(job_id=request.job_id, files=made, remarks=tuple(job.remarks))


async def _lines(source: TextIO) -> AsyncIterator[str]:
    while line := await asyncio.to_thread(source.readline):
        yield line


def main() -> None:
    # Only answers may reach the app, so anything else that is printed goes to standard error.
    answers = os.fdopen(os.dup(sys.stdout.fileno()), "w", encoding="utf-8")
    os.dup2(sys.stderr.fileno(), sys.stdout.fileno())

    def send(answer: Answer) -> None:
        answers.write(answer.model_dump_json() + "\n")
        answers.flush()

    asyncio.run(Service(selected_model(), send).serve(_lines(sys.stdin)))
    # Without this, a step that is still working in another program would keep us alive.
    os._exit(0)


if __name__ == "__main__":
    main()
