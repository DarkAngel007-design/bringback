import asyncio
from pathlib import Path

import pytest
from pydantic_ai.messages import ModelMessage, ModelResponse, ToolCallPart
from pydantic_ai.models.function import AgentInfo, FunctionModel

from agent import notes
from agent.tools.helper import ToolError
from agent.tools.ocr_image import PhotoText


def test_finds_photos_in_folders_in_order(tmp_path: Path) -> None:
    for name in ("b.JPG", "a.heic", "notes.txt", ".hidden.jpg"):
        (tmp_path / name).touch()
    single = tmp_path / "notes.txt"
    found = notes.find_photos([str(tmp_path), str(single)])
    assert [file.name for file in found] == ["a.heic", "b.JPG", "notes.txt"]


def test_never_picks_a_name_that_is_taken(tmp_path: Path) -> None:
    assert notes.free_name(tmp_path).name == "notes.pdf"
    (tmp_path / "notes.pdf").touch()
    (tmp_path / "notes 2.pdf").touch()
    assert notes.free_name(tmp_path).name == "notes 3.pdf"


def respond(messages: list[ModelMessage], info: AgentInfo) -> ModelResponse:
    answer = {"title": "Plan", "sections": [{"heading": "", "points": ["Call Tom"]}]}
    return ModelResponse([ToolCallPart(info.output_tools[0].name, answer)])


def test_says_which_photos_did_not_help(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> None:
    read = [
        PhotoText(file="/x/good.jpg", text="Call Tom", lines=()),
        PhotoText(file="/x/wall.jpg", text="", lines=()),
        PhotoText(file="/x/broken.jpg", error="This file is missing or is not a photo."),
    ]
    made: list[str] = []
    monkeypatch.setattr(notes, "ocr_image", lambda photos: read)
    monkeypatch.setattr(notes, "make_pdf", lambda text, file: made.append(text))
    photos = [Path("good.jpg")]
    remarks = asyncio.run(notes.make_notes(photos, tmp_path / "a.pdf", FunctionModel(respond)))
    assert remarks == [
        "broken.jpg: This file is missing or is not a photo.",
        "wall.jpg: No text was found.",
    ]
    assert made == ["# Plan\n\n- Call Tom\n"]


def test_no_photos_is_a_clear_error(tmp_path: Path) -> None:
    with pytest.raises(ToolError, match="no photos"):
        asyncio.run(notes.make_notes([], tmp_path / "a.pdf", FunctionModel(respond)))
