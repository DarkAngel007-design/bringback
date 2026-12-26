"""Says what a plan will do, for the person who has to approve it.

Code writes this from the steps themselves. If the model described its own plan, the words could
differ from what runs. See decision 023.
"""

from collections.abc import Sequence
from typing import assert_never

from agent.files import JobFile
from agent.planner.plan import (
    AppendCsv,
    ConvertFile,
    CopyPage,
    ExtractFields,
    MakeExcel,
    MakePdf,
    MakeWord,
    OcrImage,
    Plan,
    Step,
    WriteNotes,
)


def describe(plan: Plan, files: Sequence[JobFile]) -> list[str]:
    """One sentence for each step, in order."""
    names = {file.id: file.name for file in files}
    read = {i for step in plan.steps if isinstance(step, OcrImage) for i in step.inputs}
    photos = "photo" if len(read) == 1 else "photos"
    return [
        _describe(step, [names[i] for i in step.inputs if i in names], photos)
        for step in plan.steps
    ]


def unused(plan: Plan, files: Sequence[JobFile]) -> list[str]:
    """The names of files that no step reads. The person should know before saying yes."""
    read = {source for step in plan.steps for source in step.inputs}
    return [file.name for file in files if file.id not in read]


def _describe(step: Step, names: Sequence[str], photos: str) -> str:
    match step:
        case OcrImage():
            return f"Read the text in {_these(names, 'photo')}"
        case CopyPage():
            which = _these(names, "photo")
            return f"Copy {which} as it looks into the PDF “{step.args.name}”, with typed words"
        case WriteNotes():
            return "Turn the text into clean notes"
        case MakePdf():
            # Every text comes from photos, so there is always one to add. See decision 041.
            return f"Make the PDF “{step.args.name}”, with your {photos} at the end"
        case MakeWord():
            return f"Make the Word document “{step.args.name}”"
        case ExtractFields():
            return f"Find {', '.join(step.args.fields)} in the text"
        case AppendCsv():
            return f"Make the CSV file “{step.args.name}”"
        case MakeExcel():
            return f"Make the Excel file “{step.args.name}”"
        case ConvertFile():
            wishes = []
            if step.args.to:
                wishes.append(f"to {step.args.to.upper()}")
            if step.args.max_mb:
                wishes.append(f"to at most {step.args.max_mb:g} MB")
            which = _these(names, "file") if names else "the result"
            return f"Convert {which} {' and '.join(wishes)}, as a copy"
        case _:
            assert_never(step)


def _these(names: Sequence[str], kind: str) -> str:
    if len(names) == 1:
        return f"“{names[0]}”"
    if len(names) <= 3:
        return ", ".join(f"“{name}”" for name in names)
    return f"{len(names)} {kind}s"
