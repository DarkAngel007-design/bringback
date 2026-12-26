"""Reading photos, with prepared answers in place of a model."""

import asyncio
import json
import subprocess
from pathlib import Path

import pytest
from pydantic_ai.exceptions import ModelAPIError
from pydantic_ai.messages import (
    BinaryContent,
    ModelMessage,
    ModelResponse,
    TextPart,
    UserPromptPart,
)
from pydantic_ai.models.function import AgentInfo, FunctionModel

from agent.tools import read_photos as tool
from agent.tools.helper import REPOSITORY, ToolError
from agent.tools.ocr_image import PhotoText
from agent.tools.read_photos import NOT_SURE, Reading, goes_in_circles, read_photos, tidy

PHOTO = Path("board.jpg")


class Eyes:
    """A model that says it sees this."""

    def __init__(self, sees: str, *, cut_off: bool = False) -> None:
        self.shown: list[BinaryContent] = []
        self.sees, self.cut_off = sees, cut_off
        self.model = FunctionModel(self._look)

    def _look(self, messages: list[ModelMessage], info: AgentInfo) -> ModelResponse:
        assert info.function_tools == [], "a model must never get a tool that does anything"
        for part in messages[-1].parts:
            if isinstance(part, UserPromptPart):
                self.shown += [item for item in part.content if isinstance(item, BinaryContent)]
        end = "length" if self.cut_off else "stop"
        return ModelResponse([TextPart(self.sees)], finish_reason=end)


@pytest.fixture(autouse=True)
def _apple(monkeypatch: pytest.MonkeyPatch) -> None:
    """The photo becomes a small picture, and Apple's reader sees "Second reader" in it."""
    answer = json.dumps({"v": 1, "jpeg": "aGVsbG8="}).encode()
    monkeypatch.setattr(tool, "run_helper", lambda *_, **__: answer)
    second = [PhotoText(file="board.jpg", text="Second reader", lines=())]
    monkeypatch.setattr(tool, "ocr_image", lambda photos: second)


def read(eyes: Eyes) -> Reading:
    return asyncio.run(read_photos([PHOTO], eyes.model))[0]


def test_model_gets_the_picture_and_its_text_is_used() -> None:
    eyes = Eyes("Call Tom\n→ before Friday")
    assert read(eyes) == Reading(PHOTO, "Call Tom\n→ before Friday", jpeg=b"hello")
    assert [(shown.data, shown.media_type) for shown in eyes.shown] == [(b"hello", "image/jpeg")]


def test_structures_are_marked() -> None:
    assert "```\nCHO\n|\nCH2OH\n```" in read(Eyes("Sugar\nCHO\n|\nCH2OH\n|")).text.replace(
        "\n|\n```", "\n```"
    )


@pytest.mark.parametrize(
    "eyes", [Eyes("[?]\n" * 90, cut_off=True), Eyes("[?]"), Eyes("Tom and\n" * 20)]
)
def test_stuck_model_is_replaced_by_the_second_reader(eyes: Eyes) -> None:
    assert read(eyes) == Reading(PHOTO, "Second reader", NOT_SURE, b"hello")


def test_stuck_model_gets_a_second_look_before_the_second_reader() -> None:
    answers = iter(["Tom and\n" * 20, "Call Tom"])

    def look(messages: list[ModelMessage], info: AgentInfo) -> ModelResponse:
        return ModelResponse([TextPart(next(answers))])

    assert asyncio.run(read_photos([PHOTO], FunctionModel(look))) == [
        Reading(PHOTO, "Call Tom", jpeg=b"hello")
    ]


def test_answer_that_was_cut_off_is_not_passed_off_as_complete() -> None:
    assert read(Eyes("First half of the page", cut_off=True)).remark == NOT_SURE


def test_photo_without_text_says_so(monkeypatch: pytest.MonkeyPatch) -> None:
    empty = [PhotoText(file="board.jpg", text="", lines=())]
    monkeypatch.setattr(tool, "ocr_image", lambda photos: empty)
    assert read(Eyes("[?]")) == Reading(PHOTO, remark="No text was found.", jpeg=b"hello")


def test_broken_photo_is_mentioned_and_not_sent(monkeypatch: pytest.MonkeyPatch) -> None:
    answer = json.dumps({"v": 1, "error": "This is not a photo."}).encode()
    monkeypatch.setattr(tool, "run_helper", lambda *_, **__: answer)
    eyes = Eyes("never asked")
    assert read(eyes) == Reading(PHOTO, remark="This is not a photo.")
    assert eyes.shown == []


def test_closed_ollama_is_a_clear_error() -> None:
    def closed(messages: list[ModelMessage], info: AgentInfo) -> ModelResponse:
        raise ModelAPIError("qwen", "connection refused")

    with pytest.raises(ToolError, match="Ollama"):
        asyncio.run(read_photos([PHOTO], FunctionModel(closed)))


def test_answers_are_tidied() -> None:
    assert tidy("```\nOne  \n[?]\n[?]\nTwo\n```") == "One\n[?]\nTwo"
    assert tidy("[?]\n[?]") == ""
    assert tidy("There is no text in this photo.") == ""
    assert tidy("The image contains no readable text.") == ""
    assert tidy("There is no text in chapter 3\nask Tom") != ""
    assert tidy("Date: ______\nPage ____\nDate: 3 May\nsnake_case") == "Date: 3 May\nsnake_case"
    assert not goes_in_circles("67\n67\n67")


@pytest.mark.mac
def test_prepares_a_real_photo(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.undo()
    build = ["swift", "build", "--package-path", str(REPOSITORY / "mac/Core")]
    subprocess.run([*build, "--product", "photo-for-model"], check=True, capture_output=True)
    prepared = tool.picture(Path(__file__).parent / "whiteboard.png", 1600)
    assert prepared.jpeg is not None
    assert prepared.jpeg.startswith(b"\xff\xd8")
    assert (
        tool.picture(tmp_path / "missing.jpg", 1600).error
        == "This file is missing or is not a photo."
    )
