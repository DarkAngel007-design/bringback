import asyncio
from pathlib import Path

import pytest

from agent import __main__ as main
from agent.files import collect, free_name
from agent.planner.planner import Plan
from agent.runner import run as runner
from agent.tests.scripted import Script
from agent.tools.read_photos import Reading

PLAN = {
    "steps": [
        {"id": "s1", "tool": "ocr_image", "inputs": ["file_01"], "args": {}},
        {"id": "s2", "tool": "write_notes", "inputs": ["s1"], "args": {}},
        {"id": "s3", "tool": "make_pdf", "inputs": ["s2"], "args": {"name": "text.pdf"}},
    ]
}


@pytest.fixture
def photo(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    photo = tmp_path / "in" / "board.jpg"
    photo.parent.mkdir()
    photo.write_bytes(b"the original")

    async def read(*_: object) -> list[Reading]:
        return [Reading(photo, "Hello")]

    async def keep(texts: tuple[str, ...], model: object) -> str:
        return texts[0]

    monkeypatch.setattr(runner, "read_photos", read)
    monkeypatch.setattr(runner, "write_notes", keep)
    monkeypatch.setattr(runner, "make_pdf", lambda text, file, photos: file.write_text(text))
    return photo


def do(script: Script, photo: Path, answer: str) -> list[Path]:
    target = photo.parents[1]
    files = collect([str(photo)])
    return asyncio.run(main.do("make a pdf", files, target, script.model, lambda question: answer))


def test_yes_makes_the_file_and_leaves_the_original_alone(photo: Path) -> None:
    (made,) = do(Script(PLAN), photo, "y")
    assert made == photo.parents[1] / "text.pdf"
    assert made.read_text() == "Hello"
    assert photo.read_bytes() == b"the original"


def test_a_second_run_does_not_replace_the_first_result(photo: Path) -> None:
    do(Script(PLAN), photo, "yes")
    (second,) = do(Script(PLAN), photo, "Y")
    assert second.name == "text 2.pdf"


@pytest.mark.parametrize("answer", ["", "n", "no", "ok maybe", "yy"])
def test_anything_but_yes_does_nothing(
    photo: Path, monkeypatch: pytest.MonkeyPatch, answer: str
) -> None:
    async def never(*_: object) -> None:
        raise AssertionError("ran without approval")

    monkeypatch.setattr(main, "run", never)
    assert do(Script(PLAN), photo, answer) == []
    assert not list(photo.parents[1].glob("*.pdf"))


def test_the_approved_plan_is_the_one_that_runs(
    photo: Path, monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    ran: list[Plan] = []

    async def remember(plan: Plan, *_: object) -> tuple[Path, ...]:
        ran.append(plan)
        return ()

    monkeypatch.setattr(main, "run", remember)
    script = Script(PLAN)
    do(script, photo, "y")
    assert ran == [Plan.model_validate(PLAN)]
    assert len(script.asked) == 1, "the model must not be asked again after the yes"
    assert "Read the text in “board.jpg”" in capsys.readouterr().out


def test_what_cannot_be_done_is_said_without_asking(
    photo: Path, capsys: pytest.CaptureFixture[str]
) -> None:
    def ask(question: str) -> str:
        raise AssertionError("there is nothing to approve")

    script = Script({"cannot_do": "I can't send email."})
    files = collect([str(photo)])
    assert asyncio.run(main.do("email it", files, photo.parent, script.model, ask)) == []
    assert "I can't send email." in capsys.readouterr().out


def test_files_are_collected_in_order(tmp_path: Path) -> None:
    for name in ("b.JPG", "a.heic", ".hidden", "notes.txt"):
        (tmp_path / name).touch()
    found = collect([str(tmp_path)])
    assert [(f.id, f.name, f.is_photo) for f in found] == [
        ("file_01", "a.heic", True),
        ("file_02", "b.JPG", True),
        ("file_03", "notes.txt", False),
    ]
    with pytest.raises(FileNotFoundError):
        collect([str(tmp_path / "missing.jpg")])


def test_free_name_counts_up(tmp_path: Path) -> None:
    assert free_name(tmp_path, "a.pdf").name == "a.pdf"
    (tmp_path / "a.pdf").touch()
    (tmp_path / "a 2.pdf").touch()
    assert free_name(tmp_path, "a.pdf").name == "a 3.pdf"
