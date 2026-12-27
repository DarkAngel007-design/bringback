import asyncio
import json
import subprocess
import sys
from collections.abc import AsyncIterator, Awaitable, Callable
from pathlib import Path
from typing import Any

import pytest

from agent import service
from agent.runner import run as runner
from agent.service import ANSWER, REQUEST, Answer, Service
from agent.tests.scripted import Script
from agent.tools.helper import REPOSITORY, ToolError
from agent.tools.read_photos import Reading

EXAMPLES = json.loads((REPOSITORY / "protocol/examples/agent.json").read_text(encoding="utf-8"))
PLAN = {
    "steps": [
        {"id": "s1", "tool": "ocr_image", "inputs": ["file_01"], "args": {}},
        {"id": "s2", "tool": "write_notes", "inputs": ["s1"], "args": {}},
        {"id": "s3", "tool": "make_pdf", "inputs": ["s2"], "args": {"name": "text.pdf"}},
    ]
}


@pytest.fixture
def photo(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    photo = tmp_path / "board.jpg"
    photo.write_bytes(b"photo")

    async def read(*_: object) -> list[Reading]:
        return [Reading(photo, "Hello")]

    async def keep(texts: tuple[str, ...], model: object) -> str:
        return texts[0]

    monkeypatch.setattr(runner, "read_photos", read)
    monkeypatch.setattr(runner, "write_notes", keep)
    monkeypatch.setattr(runner, "make_pdf", lambda text, file, photos: file.write_text(text))
    return photo


def talk(
    script: Script, *requests: dict[str, Any] | str, until: Callable[[], bool] | None = None
) -> list[dict[str, Any]]:
    """Send these requests, wait for the jobs, and return every answer."""
    answers: list[Answer] = []
    running = Service(script.model, answers.append)

    async def lines() -> AsyncIterator[str]:
        for request in requests:
            yield request if isinstance(request, str) else json.dumps(request)
            # Let the job begin before the next line arrives.
            await asyncio.sleep(0)
        while running._jobs and not all(job.done() for job in running._jobs.values()):
            await asyncio.sleep(0.01)

    asyncio.run(running.serve(lines()))
    return [answer.model_dump(mode="json") for answer in answers]


def plan_request(photo: Path) -> dict[str, Any]:
    return {"type": "plan", "job_id": "job_1", "instruction": "make a pdf", "files": [str(photo)]}


def run_request(photo: Path, plan: dict[str, Any] = PLAN) -> dict[str, Any]:
    folder = str(photo.parent / "job")
    return {"type": "run", "job_id": "job_1", "plan": plan, "files": [str(photo)], "folder": folder}


def test_shared_examples_are_understood() -> None:
    for example in EXAMPLES["from_app"]:
        assert REQUEST.dump_python(REQUEST.validate_python(example), mode="json") == example
    for example in EXAMPLES["from_agent"]:
        assert ANSWER.dump_python(ANSWER.validate_python(example), mode="json") == example


def test_plan_comes_back_and_runs_as_it_was(photo: Path) -> None:
    (planned,) = talk(Script(PLAN), plan_request(photo))
    assert planned["type"] == "planned"
    assert planned["sentences"] == [
        "Read the text in “board.jpg”",
        "Turn the text into clean notes",
        "Make the PDF “text.pdf”, with your photo at the end",
    ]
    *steps, done = talk(Script(), run_request(photo, planned["plan"]))
    assert [step["number"] for step in steps] == [0, 1, 2]
    assert Path(done["files"][0]).read_text() == "Hello"


def test_what_cannot_be_done_is_said(photo: Path) -> None:
    (answer,) = talk(Script({"cannot_do": "I can't send email."}), plan_request(photo))
    assert (answer["type"], answer["reason"]) == ("cannot_do", "I can't send email.")


def test_plan_that_does_not_fit_the_files_is_refused(photo: Path) -> None:
    steps = [{**PLAN["steps"][0], "inputs": ["file_02"]}, *PLAN["steps"][1:]]
    (answer,) = talk(Script(), run_request(photo, {"steps": steps}))
    assert answer["type"] == "failed"
    assert not (photo.parent / "job").exists()


def test_missing_file_is_named(photo: Path) -> None:
    photo.unlink()
    (answer,) = talk(Script(), plan_request(photo))
    assert "board.jpg" in answer["message"]


@pytest.mark.parametrize("error", [ToolError("Ollama is closed."), ValueError("secret text")])
def test_every_failure_reaches_the_app(
    photo: Path,
    monkeypatch: pytest.MonkeyPatch,
    capsys: pytest.CaptureFixture[str],
    error: Exception,
) -> None:
    async def fail(*_: object) -> None:
        raise error

    monkeypatch.setattr(runner, "read_photos", fail)
    *_, answer = talk(Script(), run_request(photo))
    assert answer["type"] == "failed"
    assert "secret text" not in answer["message"] + capsys.readouterr().err


def test_cancelled_job_says_nothing_more(photo: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    async def wait(*_: object) -> Awaitable[None]:
        await asyncio.sleep(30)
        raise AssertionError("was not cancelled")

    monkeypatch.setattr(service, "make_plan", wait)
    cancel = {"type": "cancel", "job_id": "job_1"}
    assert talk(Script(), plan_request(photo), cancel) == []


OPEN = {"steps": [{"id": "s1", "tool": "open_app", "inputs": [], "args": {"name": "Spotify"}}]}


@pytest.mark.parametrize(
    ("answer", "kind", "field", "text"),
    [
        (OPEN, "planned", "sentences", ["Open Spotify on the Mac"]),
        ({"question": "Which day?"}, "question", "question", "Which day?"),
        ({"cannot_do": "I can't buy things."}, "cannot_do", "reason", "I can't buy things."),
        ({"not_for_me": True}, "nothing", "job_id", "job_1"),
    ],
)
def test_spoken_words_get_an_answer(
    answer: dict[str, Any], kind: str, field: str, text: object
) -> None:
    # A question or a no is thought about once more.
    script = Script(answer, answer)
    (said,) = talk(script, {"type": "ask", "job_id": "job_1", "words": "open Spotify"})
    assert (said["type"], said[field]) == (kind, text)
    assert script.question == "open Spotify"


@pytest.mark.parametrize("error", [None, OSError("closed")])
def test_warming_up_says_nothing(monkeypatch: pytest.MonkeyPatch, error: OSError | None) -> None:
    calls = []

    def warm() -> None:
        calls.append(1)
        if error:
            raise error

    monkeypatch.setattr(service, "warm_up", warm)
    assert talk(Script(), {"type": "warm", "job_id": "job_1"}) == []
    assert calls == [1]


def test_a_spoken_plan_cannot_run_yet(photo: Path) -> None:
    (answer,) = talk(Script(), run_request(photo, OPEN))
    assert answer["type"] == "failed"


def test_nonsense_does_not_stop_the_service(photo: Path) -> None:
    answers = talk(Script(PLAN), "nonsense", '{"type":"delete"}', plan_request(photo))
    assert [answer["type"] for answer in answers] == ["planned"]


def test_program_answers_only_json_and_ends_with_the_app(tmp_path: Path) -> None:
    """The real program, with a request that needs no model."""
    missing = str(tmp_path / "no.jpg")
    request = {"type": "plan", "job_id": "job_1", "instruction": "x", "files": [missing]}
    with subprocess.Popen(
        [sys.executable, "-m", "agent.service"],
        cwd=REPOSITORY,
        stdin=subprocess.PIPE,
        stdout=subprocess.PIPE,
        text=True,
    ) as program:
        assert program.stdin is not None
        assert program.stdout is not None
        program.stdin.write(json.dumps(request) + "\n")
        program.stdin.flush()
        assert json.loads(program.stdout.readline())["type"] == "failed"
        program.stdin.close()
        assert program.wait(timeout=10) == 0
