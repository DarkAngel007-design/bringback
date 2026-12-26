"""Good plans pass, and every rule refuses the plan that breaks it."""

from typing import Any

import pytest
from pydantic import ValidationError

from agent.planner.plan import CannotDo, Plan, check_plan

FILES = {"file_01", "file_02", "file_03"}


def step(step_id: str, tool: str, inputs: list[str], **args: Any) -> dict[str, Any]:  # noqa: ANN401
    return {"id": step_id, "tool": tool, "inputs": inputs, "args": args}


def problems(*steps: dict[str, Any]) -> list[str]:
    return check_plan(Plan.model_validate({"steps": steps}), FILES)


NOTES = [
    step("s1", "ocr_image", ["file_01", "file_02", "file_03"]),
    step("s2", "write_notes", ["s1"]),
    step("s3", "make_pdf", ["s2"], name="notes.pdf"),
]
RECEIPTS = [
    step("s1", "ocr_image", ["file_01"]),
    step("s2", "ocr_image", ["file_02"]),
    step("s3", "extract_fields", ["s1", "s2"], fields=["date", "shop", "total"]),
    step("s4", "append_csv", ["s3"], name="receipts.csv"),
]
WORD = [*NOTES[:2], step("s3", "make_word", ["s2"], name="notes.docx")]
EXCEL = [*RECEIPTS[:3], step("s4", "make_excel", ["s3"], name="receipts.xlsx")]
CONVERT = [step("s1", "convert_file", ["file_01"], to="jpg", max_mb=2)]


@pytest.mark.parametrize(
    "steps",
    [NOTES, WORD, RECEIPTS, EXCEL, CONVERT],
    ids=["notes", "word", "receipts", "excel", "convert"],
)
def test_good_plan_passes(steps: list[dict[str, Any]]) -> None:
    assert problems(*steps) == []


def test_saved_plan_comes_back_the_same() -> None:
    """The plan that runs must be exactly the one the person approved."""
    plan = Plan.model_validate({"steps": NOTES})
    assert Plan.model_validate_json(plan.model_dump_json()) == plan


def test_approved_plan_cannot_be_changed() -> None:
    plan = Plan.model_validate({"steps": CONVERT})
    with pytest.raises(ValidationError):
        plan.steps[0].id = "s2"


@pytest.mark.parametrize(
    "bad",
    [
        step("s1", "delete_files", ["file_01"]),
        step("s1", "convert_file", ["file_01"], to="exe"),
        step("s1", "convert_file", ["file_01"]),
        step("s1", "convert_file", ["file_01"], max_mb=0),
        step("s1", "convert_file", [], to="jpg"),
        step("s1", "convert_file", ["file_01"], to="jpg", quality=1),
        step("step one", "convert_file", ["file_01"], to="jpg"),
        step("s1\n", "convert_file", ["file_01"], to="jpg"),
        step("s1", "make_pdf", ["file_01"], name="../notes.pdf"),
        step("s1", "make_pdf", ["file_01"], name="notes.exe"),
        step("s1", "make_word", ["file_01"], name="notes.pdf"),
        step("s1", "make_excel", ["file_01"], name="receipts.csv"),
        step("s1", "make_pdf", ["file_01"], name="notes.pdf\n"),
        step("s1", "append_csv", ["file_01"], name="a\\b.csv"),
        step("s1", "extract_fields", ["file_01"], fields=[]),
        step("s1", "extract_fields", ["file_01"], fields=[" "]),
    ],
    ids=lambda bad: f"{bad['tool']} {bad['args']}"[:50],
)
def test_types_refuse_a_bad_step(bad: dict[str, Any]) -> None:
    with pytest.raises(ValidationError):
        Plan.model_validate({"steps": [bad]})


def test_types_refuse_an_empty_or_endless_plan() -> None:
    many = [step(f"s{n}", "convert_file", ["file_01"], to="jpg") for n in range(1, 22)]
    for steps in ([], many):
        with pytest.raises(ValidationError):
            Plan.model_validate({"steps": steps})


def test_two_steps_cannot_share_an_id() -> None:
    found = problems(
        step("s1", "ocr_image", ["file_01"]), step("s1", "make_pdf", ["s1"], name="a.pdf")
    )
    assert found == ["s1 is used twice as an ID. Give every step its own."]


def test_a_step_cannot_read_a_later_one() -> None:
    found = problems(
        step("s1", "make_pdf", ["s2"], name="a.pdf"), step("s2", "ocr_image", ["file_01"])
    )
    assert "s1 reads s2, which is not a file or earlier step." in found


def test_a_step_cannot_read_itself() -> None:
    assert problems(step("s1", "convert_file", ["s1"], to="jpg")) == [
        "s1 reads s1, which is not a file or earlier step."
    ]


def test_a_step_cannot_read_a_file_from_outside_the_job() -> None:
    assert problems(step("s1", "convert_file", ["file_99"], to="jpg")) == [
        "s1 reads file_99, which is not a file or earlier step."
    ]


def test_a_step_must_get_the_kind_it_reads() -> None:
    assert problems(step("s1", "make_pdf", ["file_01"], name="a.pdf")) == [
        "s1 (make_pdf) reads text, but file_01 is files."
    ]


def test_an_input_cannot_be_listed_twice() -> None:
    assert problems(step("s1", "convert_file", ["file_01", "file_01"], to="jpg")) == [
        "s1 lists the same input more than once."
    ]


def test_the_last_step_must_make_a_file() -> None:
    assert problems(*NOTES[:2]) == [
        "The last step, s2 (write_notes), does not make a file. "
        "Keep it, and add a step after it that does."
    ]


def test_no_result_may_be_lost() -> None:
    """Only the last step's files are sent back, so the first photo here would vanish."""
    assert problems(
        step("s1", "convert_file", ["file_01"], to="jpg"),
        step("s2", "convert_file", ["file_02"], to="jpg"),
    ) == ["Nothing uses the result of s1."]


def test_every_problem_is_reported_at_once() -> None:
    found = problems(
        step("s1", "ocr_image", ["file_99"]),
        step("s2", "extract_fields", ["file_01"], fields=["a"]),
    )
    assert len(found) == 4


def test_cannot_do_needs_a_reason() -> None:
    assert CannotDo(cannot_do="I can't send email.").cannot_do
    with pytest.raises(ValidationError):
        CannotDo(cannot_do=" ")
