"""Copying a page as it looks: which lines are typed, and which stay as ink."""

import asyncio
import json
from pathlib import Path

import pytest
from pydantic_ai.exceptions import ModelAPIError
from pydantic_ai.messages import ModelMessage, ModelResponse, TextPart
from pydantic_ai.models.function import AgentInfo, FunctionModel

from agent.tools import copy_page as tool
from agent.tools import read_photos as reading
from agent.tools.copy_page import NOT_TYPED, Found, agreed, lines_in, read_pages
from agent.tools.helper import ToolError
from agent.tools.ocr_image import Line, PhotoText

PHOTO = Path("page.jpg")


def exact(text: str, left: float, top: float, width: float = 0.4, slant: float = 0) -> Line:
    return Line(text=text, confidence=1, box=(left, top, width, 0.03), slant=slant)


def found(text: str, left: float, top: float, width: float = 0.4) -> Found:
    box = (left * 1000, top * 1000, (left + width) * 1000, (top + 0.03) * 1000)
    return Found(box=box, text=text)


def typed(mine: Found, *others: Line) -> list[str]:
    return [piece.text for piece in agreed([mine], others)[0]]


def test_better_text_goes_to_the_exact_place() -> None:
    line = exact("glucose -l- phosphale", 0.2, 0.5, slant=0.01)
    pieces, left_over = agreed([found("glucose-1-phosphate", 0.12, 0.505)], [line])
    assert [(piece.text, piece.before) for piece in pieces] == [("glucose-1-phosphate", 0)]
    assert pieces[0].box == pytest.approx((0.2, 0.5, 0.4, 0.03))
    assert pieces[0].slant == pytest.approx(0.01)
    assert left_over == []


def test_line_that_only_one_reader_found_stays_as_ink() -> None:
    other = exact("Phospho", 0.5, 0.2)
    assert agreed([found("dizzy glucose", 0.5, 0.2)], [other]) == ([], [other])
    assert typed(found("Phospho", 0.5, 0.8), other) == []  # the same word elsewhere


@pytest.mark.parametrize("formula", ["HO - C - H", "CH2OH", "CHO", "CH₂-O-P-O⁻", "C = O"])
def test_formulas_are_never_typed(formula: str) -> None:
    """The model once wrote HO - C - H for H - C - OH, which is another molecule."""
    assert typed(found(formula, 0.2, 0.2), exact(formula, 0.2, 0.2)) == []


def test_one_doubtful_word_keeps_the_whole_line_as_ink() -> None:
    """From a real page in English and Hindi, which the model read as English."""
    seen = exact("glucase molacule to neeche wali chain mai", 0.1, 0.4, 0.5)
    assert typed(found("glucose molecule to reach end chain mai", 0.1, 0.4, 0.5), seen) == []


@pytest.mark.parametrize(
    ("mine", "other", "is_typed"),
    [
        ("glucose + phosphate (1) removed", "glucose 1 phosphate (1) removed", False),
        ("Total amount 695", "Total amount 595", False),
        ("it will reach 4 carbons", "it will reach H carbons", True),
        ("moves 2,3,4 from here", "moves 2,3:4 from here", True),
    ],
)
def test_numbers_must_not_contradict_each_other(mine: str, other: str, is_typed: bool) -> None:
    assert bool(typed(found(mine, 0.1, 0.4), exact(other, 0.1, 0.4))) is is_typed


def test_missing_words_at_the_start_are_counted() -> None:
    (piece,), _ = agreed(
        [found("it will reach carbons", 0.1, 0.4)], [exact("will reach carbons", 0.15, 0.4)]
    )
    assert piece.before == 1


def test_missing_words_at_the_end_keep_the_line_as_ink() -> None:
    assert (
        typed(
            found("glycogen phosphorylase breaks", 0.1, 0.4),
            exact("glycogen phosphorylase", 0.1, 0.4),
        )
        == []
    )


def test_two_rows_are_not_typed_as_one() -> None:
    rows = [exact("changes the position of", 0.5, 0.4), exact("phosphate", 0.6, 0.43, 0.2)]
    assert typed(found("changes the position of phosphate", 0.5, 0.41), *rows) == []


def test_arrow_is_typed_only_if_it_is_inside_the_box() -> None:
    assert typed(found("site of action", 0.1, 0.4), exact("→ site of action", 0.1, 0.4)) == [
        "→ site of action"
    ]
    assert typed(found("→ site of action", 0.1, 0.4), exact("site of action", 0.15, 0.4)) == [
        "site of action"
    ]


def test_broken_and_repeated_answers_are_left_out() -> None:
    answer = "Here:\n[1,2,3,4] Hello\n[1,2,3,4] Hello\n[1,2,3] no\n[9,9,9,9]\n[5,6,7,8] cut o"
    assert [line.text for line in lines_in(answer)] == ["Hello", "cut o"]


def copy(
    answer: str, monkeypatch: pytest.MonkeyPatch, *lines: Line
) -> tuple[list[tool.Page], list[str]]:
    prepared = json.dumps({"v": 1, "jpeg": "aGVsbG8="}).encode()
    monkeypatch.setattr(reading, "run_helper", lambda *_, **__: prepared)
    seen = [PhotoText(file="page.jpg", text="", lines=lines)]
    monkeypatch.setattr(tool, "ocr_image", lambda photos: seen)

    def look(messages: list[ModelMessage], info: AgentInfo) -> ModelResponse:
        assert info.function_tools == [], "a model must never get a tool that does anything"
        return ModelResponse([TextPart(answer)])

    return asyncio.run(read_pages([PHOTO], FunctionModel(look)))


def test_page_knows_what_to_type_and_what_to_keep(monkeypatch: pytest.MonkeyPatch) -> None:
    lines = exact("Phospha", 0.5, 0.2), exact("scrawl", 0.1, 0.8)
    (page,), remarks = copy("[500,200,900,230] Phospho", monkeypatch, *lines)
    assert page.jpeg == b"hello"
    assert [piece.text for piece in page.pieces] == ["Phospho"]
    assert page.keep == (lines[1].box,)
    assert remarks == []


@pytest.mark.parametrize("answer", ["nonsense", "[1,2,3,4] something else"])
def test_unreadable_page_is_still_copied(monkeypatch: pytest.MonkeyPatch, answer: str) -> None:
    (page,), remarks = copy(answer, monkeypatch, exact("scrawl", 0.1, 0.8))
    assert (page.jpeg, page.pieces) == (b"hello", ())
    assert remarks == [f"page.jpg: {NOT_TYPED}"]


def test_closed_ollama_is_a_clear_error(monkeypatch: pytest.MonkeyPatch) -> None:
    async def closed(*_: object, **__: object) -> None:
        raise ModelAPIError("qwen", "connection refused")

    monkeypatch.setattr(tool.agent, "run", closed)
    with pytest.raises(ToolError, match="Ollama"):
        copy("", monkeypatch, exact("Phospho", 0.5, 0.2))
