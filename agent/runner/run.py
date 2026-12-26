"""Runs an approved plan, step by step. It never asks a model what to do next."""

import asyncio
from collections.abc import Awaitable, Callable, Sequence
from dataclasses import dataclass, field
from pathlib import Path

from pydantic_ai.models import Model

from agent.files import JobFile
from agent.planner.plan import CopyPage, MakePdf, OcrImage, Plan, WriteNotes
from agent.tools.copy_page import read_pages
from agent.tools.helper import ToolError
from agent.tools.make_pdf import make_copy, make_pdf
from agent.tools.read_photos import read_photos
from agent.tools.write_notes import write_notes


@dataclass
class Job:
    """What the steps of one job share. New files go into `folder` and nowhere else."""

    files: Sequence[JobFile]
    folder: Path
    model: Model
    remarks: list[str] = field(default_factory=list)


@dataclass(frozen=True)
class Result:
    """What a step made: files, or texts. There is one text per photo, so none gets mixed up.

    `photos` are the photos that the texts come from, upright, as JPEG. They go along to the PDF.
    """

    files: tuple[Path, ...] = ()
    texts: tuple[str, ...] = ()
    photos: tuple[bytes, ...] = field(default=(), repr=False)


async def _ocr_image(step: OcrImage, given: Result, job: Job) -> Result:
    texts: list[str] = []
    photos: list[bytes] = []
    for photo in await read_photos(given.files, job.model):
        if photo.text:
            texts.append(photo.text)
        if photo.jpeg:
            photos.append(photo.jpeg)
        if photo.remark:
            job.remarks.append(f"{photo.file.name}: {photo.remark}")
    return Result(texts=tuple(texts), photos=tuple(photos))


async def _copy_page(step: CopyPage, given: Result, job: Job) -> Result:
    pages, remarks = await read_pages(given.files, job.model)
    job.remarks += remarks
    if not pages:
        raise ToolError("None of the photos could be opened.")
    file = _new_file(job, step.id, step.args.name)
    await asyncio.to_thread(make_copy, pages, file)
    return Result(files=(file,))


async def _write_notes(step: WriteNotes, given: Result, job: Job) -> Result:
    return Result(texts=(await write_notes(given.texts, job.model),), photos=given.photos)


async def _make_pdf(step: MakePdf, given: Result, job: Job) -> Result:
    file = _new_file(job, step.id, step.args.name)
    await asyncio.to_thread(make_pdf, "\n\n".join(given.texts), file, given.photos)
    return Result(files=(file,))


type Run = Callable[..., Awaitable[Result]]

# The tools that exist. The planner is told about these and no others.
RUN: dict[str, Run] = {
    "ocr_image": _ocr_image,
    "copy_page": _copy_page,
    "write_notes": _write_notes,
    "make_pdf": _make_pdf,
}


def _new_file(job: Job, step_id: str, name: str) -> Path:
    """Where a step may write. The plan already refuses paths, and this checks once more."""
    folder = (job.folder / step_id).resolve()
    folder.mkdir(parents=True, exist_ok=True)
    file = (folder / name).resolve()
    if file.parent != folder:
        raise ToolError("The plan would write outside the job's folder.")
    return file


async def run(
    plan: Plan, job: Job, on_step: Callable[[int], None] = lambda number: None
) -> tuple[Path, ...]:
    """Run every step in order and return the files that the last one made.

    `on_step` hears the number of each step before it starts.
    """
    done = {file.id: Result(files=(file.path,)) for file in job.files}
    result = Result()
    for number, step in enumerate(plan.steps):
        on_step(number)
        inputs = [done[source] for source in step.inputs]
        given = Result(
            files=tuple(file for result in inputs for file in result.files),
            texts=tuple(text for result in inputs for text in result.texts),
            photos=tuple(photo for result in inputs for photo in result.photos),
        )
        result = done[step.id] = await RUN[step.tool](step, given, job)
    if not result.files:
        raise ToolError("The job finished without making a file.")
    return result.files
