"""What a plan is, and which plans are allowed. See decision 023.

The model fills in these types and nothing else, so it can only ask for tools that exist here,
with settings that fit. `check_plan` then looks at the plan as a whole.
"""

from enum import StrEnum
from typing import Annotated, ClassVar, Literal, Self

from pydantic import BaseModel, ConfigDict, Field, StringConstraints, model_validator


class Kind(StrEnum):
    """What a step reads or makes."""

    FILES = "files"
    TEXT = "text"
    ROWS = "rows"


class Strict(BaseModel):
    """Refuses unknown fields, and cannot be changed once made."""

    model_config = ConfigDict(extra="forbid", frozen=True)


# A bare name with the right ending, never a path. The tool must still check it before writing.
PdfName = Annotated[str, StringConstraints(pattern=r"^[^/\\\x00-\x1f\x7f]{1,100}\.pdf$")]
WordName = Annotated[str, StringConstraints(pattern=r"^[^/\\\x00-\x1f\x7f]{1,100}\.docx$")]
CsvName = Annotated[str, StringConstraints(pattern=r"^[^/\\\x00-\x1f\x7f]{1,100}\.csv$")]
ExcelName = Annotated[str, StringConstraints(pattern=r"^[^/\\\x00-\x1f\x7f]{1,100}\.xlsx$")]
FieldName = Annotated[str, StringConstraints(pattern=r"^[^\x00-\x1f\x7f]*\S[^\x00-\x1f\x7f]*$")]


class NoArgs(Strict):
    """For tools without settings."""


class PdfArgs(Strict):
    name: PdfName


class WordArgs(Strict):
    name: WordName


class CsvArgs(Strict):
    name: CsvName


class ExcelArgs(Strict):
    name: ExcelName


class FieldArgs(Strict):
    fields: tuple[Annotated[FieldName, Field(max_length=40)], ...] = Field(
        min_length=1, max_length=20, description="The columns to look for, such as date or total"
    )


class ConvertArgs(Strict):
    to: Literal["jpg", "png", "pdf"] | None = Field(
        default=None, description="Leave out to keep the format"
    )
    max_mb: float | None = Field(
        default=None, gt=0, le=1000, description="Leave out if size does not matter"
    )

    @model_validator(mode="after")
    def asks_for_something(self) -> Self:
        if self.to is None and self.max_mb is None:
            raise ValueError("set to, max_mb or both")
        return self


class BaseStep(Strict):
    """What every step has. `reads` and `makes` are ours, and the model never sees them."""

    reads: ClassVar[Kind]
    makes: ClassVar[Kind]

    id: str = Field(pattern=r"^s[1-9][0-9]?$", description="s1, s2 and so on")
    tool: str
    inputs: tuple[str, ...] = Field(
        min_length=1, description="IDs of files, or of earlier steps whose result this step reads"
    )


class OcrImage(BaseStep):
    """Reads the words in images, for a later step to work with. Layout and drawings are lost."""

    reads = Kind.FILES
    makes = Kind.TEXT
    tool: Literal["ocr_image"]
    args: NoArgs


class CopyPage(BaseStep):
    """Copies handwritten or printed pages into one PDF as they look: typed words in their places,
    with all drawings, arrows and structures. For notes in a typed or typeable format, and for
    "convert to text", "type this out", "copy", "digitise", "extract" and "as it is".
    """

    reads = Kind.FILES
    makes = Kind.FILES
    tool: Literal["copy_page"]
    args: PdfArgs


class WriteNotes(BaseStep):
    """Rewrites text as new, shorter notes. Only if the person asks to make notes or to sum up.

    Never to type out, copy, digitise, extract or convert, because it changes the words.
    """

    reads = Kind.TEXT
    makes = Kind.TEXT
    tool: Literal["write_notes"]
    args: NoArgs


class MakePdf(BaseStep):
    """Makes one PDF from text. Use this unless the person asks for Word."""

    reads = Kind.TEXT
    makes = Kind.FILES
    tool: Literal["make_pdf"]
    args: PdfArgs


class MakeWord(BaseStep):
    """Makes one Word document from text, for when the person asks for Word or wants to edit it."""

    reads = Kind.TEXT
    makes = Kind.FILES
    tool: Literal["make_word"]
    args: WordArgs


class ExtractFields(BaseStep):
    """Finds the named fields in text and makes rows."""

    reads = Kind.TEXT
    makes = Kind.ROWS
    tool: Literal["extract_fields"]
    args: FieldArgs


class AppendCsv(BaseStep):
    """Puts rows into one CSV file, which any spreadsheet app can open."""

    reads = Kind.ROWS
    makes = Kind.FILES
    tool: Literal["append_csv"]
    args: CsvArgs


class MakeExcel(BaseStep):
    """Puts rows into one Excel file, for when the person asks for Excel."""

    reads = Kind.ROWS
    makes = Kind.FILES
    tool: Literal["make_excel"]
    args: ExcelArgs


class ConvertFile(BaseStep):
    """Changes the format of files, makes them smaller, or both."""

    reads = Kind.FILES
    makes = Kind.FILES
    tool: Literal["convert_file"]
    args: ConvertArgs


Step = Annotated[
    OcrImage
    | CopyPage
    | WriteNotes
    | MakePdf
    | MakeWord
    | ExtractFields
    | AppendCsv
    | MakeExcel
    | ConvertFile,
    Field(discriminator="tool"),
]


class Plan(Strict):
    """Steps to run in order. The files the last step makes go back to the person."""

    steps: tuple[Step, ...] = Field(min_length=1, max_length=20)


class CannotDo(Strict):
    """Use this when no combination of the tools can do what the person asked."""

    cannot_do: str = Field(
        min_length=1, max_length=300, pattern=r"\S", description="Why, in one plain sentence"
    )


def check_plan(plan: Plan, file_ids: set[str]) -> list[str]:
    """Return every problem with the plan, or an empty list if it may be shown for approval.

    Each problem is one sentence that the model can act on when it is asked to try again.
    `file_ids` are the files that belong to the job.
    """
    problems: list[str] = []
    makes = dict.fromkeys(file_ids, Kind.FILES)
    unused: list[str] = []

    for step in plan.steps:
        if step.id in makes:
            problems.append(f"{step.id} is used twice as an ID. Give every step its own.")
        if len(set(step.inputs)) != len(step.inputs):
            problems.append(f"{step.id} lists the same input more than once.")
        for source in dict.fromkeys(step.inputs):
            if source not in makes:
                problems.append(f"{step.id} reads {source}, which is not a file or earlier step.")
            elif makes[source] is not step.reads:
                problems.append(
                    f"{step.id} ({step.tool}) reads {step.reads}, but {source} is {makes[source]}."
                )
            if source in unused:
                unused.remove(source)
        makes[step.id] = step.makes
        unused.append(step.id)

    last = plan.steps[-1]
    if last.makes is not Kind.FILES:
        problems.append(
            f"The last step, {last.id} ({last.tool}), does not make a file. "
            "Keep it, and add a step after it that does."
        )
    # Only the last step's files are sent back, so any other unused result would be lost.
    problems += [
        f"Nothing uses the result of {step_id}." for step_id in unused if step_id != last.id
    ]
    return problems
