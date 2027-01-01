"""Says what a plan will do, for the person who has to approve it.

Code writes this from the steps themselves. If the model described its own plan, the words could
differ from what runs. See decision 023.
"""

from collections.abc import Sequence
from typing import assert_never

from agent.files import JobFile
from agent.planner.actions import (
    CalendarOnPhone,
    DraftEmail,
    FileToPhone,
    FindFile,
    LockMac,
    OpenApp,
    OpenFile,
    OpenLink,
    PlayMusic,
    SetVolume,
    SurfaceAction,
    TextToPhone,
)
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

type Action = (
    OpenApp
    | OpenLink
    | FindFile
    | OpenFile
    | FileToPhone
    | TextToPhone
    | DraftEmail
    | CalendarOnPhone
    | PlayMusic
    | SurfaceAction
    | SetVolume
    | LockMac
)


def describe(plan: Plan, files: Sequence[JobFile]) -> list[str]:
    """One sentence for each step, in order."""
    names = {file.id: file.name for file in files}
    read = {i for step in plan.steps if isinstance(step, OcrImage) for i in step.inputs}
    photos = "photo" if len(read) == 1 else "photos"
    # A file that is still to be found has no name yet, so it is called by the number of its step.
    found = {
        step.id: f"the file from step {number}" for number, step in enumerate(plan.steps, start=1)
    }
    return [
        _describe(
            step,
            [names[i] for i in step.inputs if i in names],
            photos,
            " and ".join(f"“{names[i]}”" if i in names else found[i] for i in step.inputs),
        )
        for step in plan.steps
    ]


def unused(plan: Plan, files: Sequence[JobFile]) -> list[str]:
    """The names of files that no step reads. The person should know before saying yes."""
    read = {source for step in plan.steps for source in step.inputs}
    return [file.name for file in files if file.id not in read]


def _describe(step: Step, names: Sequence[str], photos: str, source: str) -> str:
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
            return _describe_action(step, source)


def _describe_action(step: Action, source: str) -> str:
    match step:
        case OpenApp():
            return f"Open {step.args.name} on the Mac"
        case OpenLink():
            return f"Open {step.args.url} on the Mac"
        case FindFile():
            return f"Look on the Mac for the file “{step.args.words}”"
        case OpenFile():
            return f"Open {source} on the Mac"
        case FileToPhone():
            return f"Put {source} on your phone"
        case TextToPhone():
            return f"Put this on your phone: {step.args.text}"
        case SurfaceAction():
            a = step.args
            return f"{a.target}: {a.operation} {a.label} {a.value}".strip()
        case DraftEmail():
            return f"Open an email draft: {step.args.subject or '(no subject)'}"
        case CalendarOnPhone():
            day = f"{step.args.day:%A}, {step.args.day.day} {step.args.day:%B %Y}"
            time = f" at {step.args.time:%H:%M}" if step.args.time else ""
            return f"Prepare “{step.args.title}” in the calendar on your phone, {day}{time}"
        case PlayMusic():
            words = {
                "play": "Play the music",
                "pause": "Pause the music",
                "next": "Skip to the next song",
                "previous": "Go back one song",
            }
            return words[step.args.wish] + (f" in {step.args.app}" if step.args.app else "")
        case SetVolume():
            if step.args.percent is not None:
                return f"Set the volume to {step.args.percent}%"
            return {
                "louder": "Turn the volume up",
                "quieter": "Turn the volume down",
                "mute": "Mute the Mac",
            }.get(step.args.wish, "Turn the sound back on")
        case LockMac():
            return "Lock the Mac. You unlock it yourself"
        case _:
            assert_never(step)


def _these(names: Sequence[str], kind: str) -> str:
    if len(names) == 1:
        return f"“{names[0]}”"
    if len(names) <= 3:
        return ", ".join(f"“{name}”" for name in names)
    return f"{len(names)} {kind}s"
