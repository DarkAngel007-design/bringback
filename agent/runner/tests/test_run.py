import asyncio
from pathlib import Path
from typing import Any

import pytest
from pydantic_ai.models import Model

from agent.files import JobFile
from agent.planner.plan import Plan
from agent.runner import run as runner
from agent.runner.run import Job, run
from agent.tests.scripted import Script
from agent.tools.copy_page import Page
from agent.tools.helper import ToolError
from agent.tools.read_photos import Reading

PLAN = Plan.model_validate(
    {
        "steps": [
            {"id": "s1", "tool": "ocr_image", "inputs": ["file_01"], "args": {}},
            {"id": "s2", "tool": "ocr_image", "inputs": ["file_02"], "args": {}},
            {"id": "s3", "tool": "write_notes", "inputs": ["s1", "s2"], "args": {}},
            {"id": "s4", "tool": "make_pdf", "inputs": ["s3"], "args": {"name": "notes.pdf"}},
        ]
    }
)
NOTES = {"title": "Plan", "sections": [{"heading": "", "points": ["Call Tom", "Buy milk"]}]}


@pytest.fixture
def job(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Job:
    """Two photos that say "Call Tom" and "Buy milk", and a PDF program that writes plain text."""
    texts = {
        "a.jpg": Reading(Path("a.jpg"), "Call Tom"),
        "b.jpg": Reading(Path("b.jpg"), "Buy milk"),
        "empty.jpg": Reading(Path("empty.jpg"), remark="No text was found."),
        "hard.jpg": Reading(Path("hard.jpg"), "Buy milk", "Check this one."),
    }

    async def read(photos: tuple[Path, ...], model: Model) -> list[Reading]:
        return [texts[photo.name] for photo in photos]

    monkeypatch.setattr(runner, "read_photos", read)
    monkeypatch.setattr(runner, "make_pdf", lambda text, file, photos: file.write_text(text))
    return Job(
        files=files(tmp_path, "a.jpg", "b.jpg"), folder=tmp_path / "job", model=_model(NOTES)
    )


def files(folder: Path, *names: str) -> list[JobFile]:
    return [
        JobFile(id=f"file_{n:02}", path=folder / name, media_type="image/jpeg", size=1)
        for n, name in enumerate(names, start=1)
    ]


def _model(answer: dict[str, Any]) -> Any:  # noqa: ANN401
    return Script(answer).model


def test_steps_run_in_order_and_hand_on_their_results(job: Job) -> None:
    order: list[int] = []
    (made,) = asyncio.run(run(PLAN, job, order.append))
    assert order == [0, 1, 2, 3]
    assert made.name == "notes.pdf"
    assert made.read_text() == "# Plan\n\n- Call Tom\n- Buy milk\n"


def test_new_files_stay_in_the_job_folder(job: Job) -> None:
    (made,) = asyncio.run(run(PLAN, job))
    assert made.is_relative_to(job.folder.resolve())


def test_photo_without_text_is_mentioned(job: Job, tmp_path: Path) -> None:
    job.files = files(tmp_path, "a.jpg", "empty.jpg")
    job.model = _model({"title": "Plan", "sections": [{"heading": "", "points": ["Call Tom"]}]})
    asyncio.run(run(PLAN, job))
    assert job.remarks == ["empty.jpg: No text was found."]


def test_photos_travel_along_to_the_pdf(
    job: Job, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async def read(photos: tuple[Path, ...], model: Model) -> list[Reading]:
        name = photos[0].name
        return [Reading(photos[0], "Call Tom" if name == "a.jpg" else "", jpeg=name.encode())]

    given: list[tuple[bytes, ...]] = []

    def make_pdf(text: str, file: Path, photos: tuple[bytes, ...]) -> None:
        given.append(photos)
        file.write_text(text)

    monkeypatch.setattr(runner, "read_photos", read)
    monkeypatch.setattr(runner, "make_pdf", make_pdf)
    job.model = _model({"title": "Plan", "sections": [{"heading": "", "points": ["Call Tom"]}]})
    asyncio.run(run(PLAN, job))
    # In order, and also the one in which nothing could be read, such as a page of drawings.
    assert given == [(b"a.jpg", b"b.jpg")]


def test_uncertain_photo_is_used_and_mentioned(job: Job, tmp_path: Path) -> None:
    job.files = files(tmp_path, "a.jpg", "hard.jpg")
    (made,) = asyncio.run(run(PLAN, job))
    assert "Buy milk" in made.read_text()
    assert job.remarks == ["hard.jpg: Check this one."]


def test_failed_step_stops_the_job(job: Job, monkeypatch: pytest.MonkeyPatch) -> None:
    async def fail(photos: tuple[Path, ...], model: Model) -> list[Reading]:
        raise ToolError("broken")

    monkeypatch.setattr(runner, "read_photos", fail)
    order: list[int] = []
    with pytest.raises(ToolError, match="broken"):
        asyncio.run(run(PLAN, job, order.append))
    assert order == [0]


@pytest.mark.parametrize("name", ["../notes.pdf", "/tmp/notes.pdf", "a/b.pdf"])  # noqa: S108
def test_nothing_is_written_outside_the_job_folder(job: Job, name: str) -> None:
    """The plan refuses such names already. This is the second lock on the same door."""
    with pytest.raises(ToolError, match="outside"):
        runner._new_file(job, "s1", name)


def test_copied_page_goes_into_a_pdf(
    job: Job, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    async def read(photos: tuple[Path, ...], model: Model) -> tuple[list[Page], list[str]]:
        return [Page(photo.name.encode()) for photo in photos], ["b.jpg: Check it."]

    monkeypatch.setattr(runner, "read_pages", read)
    monkeypatch.setattr(
        runner, "make_copy", lambda pages, file: file.write_bytes(pages[0].jpeg + pages[1].jpeg)
    )
    step = {
        "id": "s1",
        "tool": "copy_page",
        "inputs": ["file_01", "file_02"],
        "args": {"name": "copy.pdf"},
    }
    (made,) = asyncio.run(run(Plan.model_validate({"steps": [step]}), job))
    assert made.read_bytes() == b"a.jpgb.jpg"
    assert job.remarks == ["b.jpg: Check it."]
