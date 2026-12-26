"""The tool on its own, with stand-ins for the Swift program, and once with the real one."""

import json
import subprocess
from pathlib import Path

import pytest

from agent.tools import ocr_image as tool
from agent.tools.helper import REPOSITORY, ToolError
from agent.tools.ocr_image import ocr_image

PHOTO = Path(__file__).parent / "whiteboard.png"


@pytest.fixture
def stand_in(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Path:
    """A program that takes the place of `read-text`. Each test decides what it does."""
    path = tmp_path / "read-text"
    monkeypatch.setenv("BRINGBACK_READ_TEXT", str(path))
    return path


def acts(path: Path, script: str) -> None:
    path.write_text(f"#!/bin/sh\n{script}\n")
    path.chmod(0o755)


def answers(path: Path, *photos: dict[str, object]) -> None:
    (path.parent / "answer.json").write_text(json.dumps({"v": 1, "photos": photos}))
    acts(path, f'cat "{path.parent}/answer.json"')


def test_no_photos_need_no_program() -> None:
    assert ocr_image([]) == []


def test_one_bad_photo_does_not_stop_the_others(stand_in: Path, tmp_path: Path) -> None:
    good, bad = tmp_path.resolve() / "a.jpg", tmp_path.resolve() / "b.jpg"
    line = {"text": "Hello", "confidence": 0.5, "box": [0.1, 0.1, 0.2, 0.05]}
    answers(
        stand_in,
        {"file": str(good), "text": "Hello", "lines": [line]},
        {"file": str(bad), "error": "This file is missing or is not a photo."},
    )
    first, second = ocr_image([good, bad])
    assert (first.text, first.error) == ("Hello", None)
    assert (second.text, second.error) == (None, "This file is missing or is not a photo.")


def test_missing_program_says_how_to_build_it(stand_in: Path) -> None:
    with pytest.raises(ToolError, match="swift build"):
        ocr_image([PHOTO])


@pytest.mark.parametrize(
    "script",
    [
        "exit 3",
        "echo nonsense",
        'echo \'{"v": 2, "photos": []}\'',
        'echo \'{"v": 1, "photos": []}\'',
    ],
)
def test_broken_program_is_a_clear_error(stand_in: Path, script: str) -> None:
    acts(stand_in, script)
    with pytest.raises(ToolError):
        ocr_image([PHOTO])


def test_program_that_hangs_is_stopped(stand_in: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(tool, "SECONDS_TO_START", 0.2)
    monkeypatch.setattr(tool, "SECONDS_PER_PHOTO", 0)
    acts(stand_in, "exec sleep 20")
    with pytest.raises(ToolError, match="too long"):
        ocr_image([PHOTO])


def test_answer_with_neither_text_nor_error_is_refused(stand_in: Path) -> None:
    answers(stand_in, {"file": str(PHOTO.resolve())})
    with pytest.raises(ToolError):
        ocr_image([PHOTO])


@pytest.mark.mac
def test_reads_a_real_photo(tmp_path: Path) -> None:
    build = ["swift", "build", "--package-path", str(REPOSITORY / "mac/Core")]
    subprocess.run([*build, "--product", "read-text"], check=True, capture_output=True)
    photo, missing = ocr_image([PHOTO, tmp_path / "missing.jpg"])
    assert photo.text == "This week\nCall the printer\nOrder new chairs\n\nNext week\nTest the demo"
    assert photo.lines is not None
    assert len(photo.lines) == 5
    assert missing.error == "This file is missing or is not a photo."
