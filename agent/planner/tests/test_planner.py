import asyncio
from pathlib import Path
from typing import Any

import pytest
from pydantic_ai.exceptions import ModelAPIError
from pydantic_ai.messages import ModelMessage, ModelResponse
from pydantic_ai.models.function import AgentInfo, FunctionModel

from agent.files import JobFile
from agent.planner.describe import describe, unused
from agent.planner.plan import CannotDo, Plan
from agent.planner.planner import MOST_FILES, make_plan
from agent.tests.scripted import Script
from agent.tools.helper import ToolError

TOOLS = ("ocr_image", "write_notes", "make_pdf")


def file(number: int, name: str = "photo.jpg", media_type: str = "image/jpeg") -> JobFile:
    path = Path("/photos") / name
    return JobFile(id=f"file_{number:02}", path=path, media_type=media_type, size=2_000_000)


def step(step_id: str, tool: str, inputs: list[str], **args: Any) -> dict[str, Any]:  # noqa: ANN401
    return {"id": step_id, "tool": tool, "inputs": inputs, "args": args}


NOTES = {
    "steps": [
        step("s1", "ocr_image", ["file_01"]),
        step("s2", "write_notes", ["s1"]),
        step("s3", "make_pdf", ["s2"], name="notes.pdf"),
    ]
}


def plan(script: Script, *files: JobFile, instruction: str = "make notes") -> Plan | CannotDo:
    return asyncio.run(make_plan(instruction, files or (file(1),), TOOLS, script.model))


def test_good_plan_is_returned_as_a_plan() -> None:
    script = Script(NOTES)
    assert plan(script) == Plan.model_validate(NOTES)
    assert '"instruction": "make notes"' in script.question
    assert "/photos" not in script.question, "the model has no use for where a file is"


def test_model_only_hears_of_tools_that_exist() -> None:
    script = Script(NOTES)
    plan(script)
    assert "make_pdf" in script.schemas[0]
    for missing in ("convert_file", "make_word", "append_csv"):
        assert missing not in script.schemas[0]


def test_senseless_plan_is_sent_back_with_the_reason() -> None:
    lost = {"steps": NOTES["steps"][:2]}
    script = Script(lost, NOTES)
    assert isinstance(plan(script), Plan)
    assert "does not make a file" in script.complaint


def test_a_pdf_that_would_lose_the_layout_is_sent_back() -> None:
    """The model likes to read a page and print the bare words, without its drawings."""
    bare = {
        "steps": [
            step("s1", "ocr_image", ["file_01"]),
            step("s2", "make_pdf", ["s1"], name="a.pdf"),
        ]
    }
    copy = {"steps": [step("s1", "copy_page", ["file_01"], name="a.pdf")]}
    script = Script(bare, copy)
    answer = asyncio.run(make_plan("type it", [file(1)], (*TOOLS, "copy_page"), script.model))
    assert isinstance(answer, Plan)
    assert [step.tool for step in answer.steps] == ["copy_page"]
    assert "copy_page" in script.complaint


def test_only_photos_can_be_read() -> None:
    script = Script(NOTES, {"cannot_do": "This is a video."})
    answer = plan(script, file(1, "film.mp4", "video/mp4"))
    assert answer == CannotDo(cannot_do="This is a video.")
    assert "video/mp4" in script.complaint


def test_giving_up_is_a_clear_error() -> None:
    lost = {"steps": NOTES["steps"][:2]}
    with pytest.raises(ToolError, match="other words"):
        plan(Script(lost, lost, lost))


def test_model_that_does_not_answer_is_a_clear_error() -> None:
    def fail(messages: list[ModelMessage], info: AgentInfo) -> ModelResponse:
        raise ModelAPIError("qwen", "connection refused")

    with pytest.raises(ToolError, match="Ollama"):
        asyncio.run(make_plan("make notes", [file(1)], TOOLS, FunctionModel(fail)))


@pytest.mark.parametrize(
    ("instruction", "count", "message"),
    [(" ", 1, "Say what"), ("make notes", 0, "no files"), ("make notes", MOST_FILES + 1, "many")],
)
def test_impossible_requests_never_reach_the_model(
    instruction: str, count: int, message: str
) -> None:
    script = Script()
    files = [file(number) for number in range(count)]
    with pytest.raises(ToolError, match=message):
        asyncio.run(make_plan(instruction, files, TOOLS, script.model))
    assert script.asked == []


# What the person reads before saying yes

FILES = [file(1, "a.jpg"), file(2, "b.jpg"), file(3, "c.jpg"), file(4, "d.jpg")]


def sentences(*steps: dict[str, Any]) -> list[str]:
    return describe(Plan.model_validate({"steps": steps}), FILES)


def test_plan_is_described_in_plain_words() -> None:
    assert describe(Plan.model_validate(NOTES), FILES) == [
        "Read the text in “a.jpg”",
        "Turn the text into clean notes",
        "Make the PDF “notes.pdf”, with your photo at the end",
    ]


def test_every_tool_has_a_description() -> None:
    every = [f.id for f in FILES]
    assert sentences(
        step("s1", "ocr_image", every),
        step("s2", "extract_fields", ["s1"], fields=["date", "total"]),
        step("s3", "append_csv", ["s2"], name="a.csv"),
        step("s4", "make_excel", ["s2"], name="a.xlsx"),
        step("s5", "make_word", ["s1"], name="a.docx"),
        step("s6", "convert_file", every[:2], to="png", max_mb=1.5),
        step("s7", "copy_page", every[:1], name="b.pdf"),
    ) == [
        "Read the text in 4 photos",
        "Find date, total in the text",
        "Make the CSV file “a.csv”",
        "Make the Excel file “a.xlsx”",
        "Make the Word document “a.docx”",
        "Convert “a.jpg”, “b.jpg” to PNG and to at most 1.5 MB, as a copy",
        "Copy “a.jpg” as it looks into the PDF “b.pdf”, with typed words",
    ]


def test_files_that_are_left_out_are_named() -> None:
    assert unused(Plan.model_validate(NOTES), FILES) == ["b.jpg", "c.jpg", "d.jpg"]
