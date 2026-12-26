import asyncio
from pathlib import Path
from typing import Any

import pytest

from agent.files import JobFile
from agent.planner.plan import Plan
from agent.runner import run as runner
from agent.runner.run import Job, run
from agent.tests.scripted import Script
from agent.tools.helper import ToolError
from agent.tools.ocr_image import PhotoText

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
    texts = {"a.jpg": "Call Tom", "b.jpg": "Buy milk", "empty.jpg": ""}

    def read(photos: tuple[Path, ...]) -> list[PhotoText]:
        return [PhotoText(file=str(p), text=texts[p.name], lines=()) for p in photos]

    monkeypatch.setattr(runner, "ocr_image", read)
    monkeypatch.setattr(runner, "make_pdf", lambda text, file: file.write_text(text))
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


def test_failed_step_stops_the_job(job: Job, monkeypatch: pytest.MonkeyPatch) -> None:
    def fail(photos: tuple[Path, ...]) -> list[PhotoText]:
        raise ToolError("broken")

    monkeypatch.setattr(runner, "ocr_image", fail)
    order: list[int] = []
    with pytest.raises(ToolError, match="broken"):
        asyncio.run(run(PLAN, job, order.append))
    assert order == [0]


@pytest.mark.parametrize("name", ["../notes.pdf", "/tmp/notes.pdf", "a/b.pdf"])  # noqa: S108
def test_nothing_is_written_outside_the_job_folder(job: Job, name: str) -> None:
    """The plan refuses such names already. This is the second lock on the same door."""
    with pytest.raises(ToolError, match="outside"):
        runner._new_file(job, "s1", name)
