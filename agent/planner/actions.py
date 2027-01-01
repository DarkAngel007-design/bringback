"""What the agent may do on the Mac and on the phone.

This list is the whole of it. The model fills in one of these forms for each step, so a thing with
no form here, such as deleting a file or writing to somebody, cannot be planned at all.

The text under each class name is what the model reads to choose the right tool.
"""

import datetime as dt
from typing import Annotated, ClassVar, Literal, Self

from pydantic import Field, StringConstraints, model_validator

from agent.planner.step import BaseStep, Kind, NoArgs, Strict

# One line, so nothing can hide below what the person sees before saying yes.
Line = Annotated[str, StringConstraints(pattern=r"^[^\x00-\x1f\x7f]*\S[^\x00-\x1f\x7f]*$")]
# Web pages only. Other kinds of link can start programs or open files.
WebLink = Annotated[str, StringConstraints(pattern=r"^https?://[^\s\x00-\x1f\x7f]{3,2000}$")]


class AppArgs(Strict):
    name: Annotated[Line, Field(max_length=60, description="As the Mac shows it, such as Safari")]


class LinkArgs(Strict):
    url: WebLink


class WordsArgs(Strict):
    words: Annotated[
        Line,
        Field(
            max_length=100, description="Words from the file's name or topic, such as fee receipt"
        ),
    ]


class TextArgs(Strict):
    text: str = Field(min_length=1, max_length=4000, pattern=r"\S")


class DraftArgs(Strict):
    surface: Literal["default", "gmail"] = Field(description="Gmail only if explicitly requested")
    recipient: str = Field(default="", max_length=254, pattern=r"^([^@\s,;:?&#]+@[^@\s,;:?&#]+)?$")
    subject: str = Field(default="", max_length=300)
    body: str = Field(default="", max_length=4000)


class EntryArgs(Strict):
    title: Annotated[Line, Field(max_length=100)]
    day: dt.date
    time: dt.time | None = Field(default=None, description="HH:MM. Leave out if none was said")


class Action(BaseStep):
    """A step that does something, and hands nothing on to a later step."""

    reads = Kind.NOTHING
    makes = Kind.NOTHING
    # Whether Undo can take it back. The person sees this in the plan.
    can_undo: ClassVar[bool] = True

    inputs: tuple[str, ...] = Field(default=(), max_length=0, description="Always empty")


class FileAction(Action):
    """An action with one file, which is the person's own or one that find_file found."""

    reads = Kind.FILES

    inputs: tuple[str, ...] = Field(
        min_length=1, max_length=1, description="The ID of the file, or of the find_file step"
    )


class OpenApp(Action):
    """Opens an app on the Mac."""

    tool: Literal["open_app"]
    args: AppArgs


class OpenLink(Action):
    """Opens a web page on the Mac."""

    tool: Literal["open_link"]
    args: LinkArgs


class FindFile(BaseStep):
    """Searches the Mac for one file, for a later step to open or to put on the phone."""

    reads = Kind.NOTHING
    makes = Kind.FILES

    inputs: tuple[str, ...] = Field(default=(), max_length=0, description="Always empty")
    tool: Literal["find_file"]
    args: WordsArgs


class OpenFile(FileAction):
    """Opens a file on the Mac."""

    tool: Literal["open_file"]
    args: NoArgs = NoArgs()


class FileToPhone(FileAction):
    """Puts a file from the Mac on the person's own phone."""

    tool: Literal["file_to_phone"]
    args: NoArgs = NoArgs()


class SurfaceArgs(Strict):
    target: Annotated[
        Line, Field(max_length=150, description="Exact Mac app name or website hostname")
    ]
    operation: Literal["press", "fill", "focus", "schedule"]
    label: Annotated[Line, Field(max_length=120, description="Visible accessibility label")]
    value: str = Field(
        default="", max_length=4000, description="Fill text or local ISO date and time for schedule"
    )

    @model_validator(mode="after")
    def valid_operation(self) -> Self:
        if (self.operation in {"fill", "schedule"}) != bool(self.value.strip()):
            raise ValueError("Only fill and schedule require values")
        if self.operation == "schedule":
            dt.datetime.strptime(self.value, "%Y-%m-%dT%H:%M")
        return self


class SurfaceAction(Action):
    """Use a named control in a website or Mac app. Schedule commits delayed mail only."""

    tool: Literal["surface_action"]
    args: SurfaceArgs


class DraftEmail(Action):
    """Opens an editable draft. Leave fields empty at a handoff. Never sends or schedules mail."""

    tool: Literal["draft_email"]
    args: DraftArgs


class TextToPhone(Action):
    """Puts a text or a link on the person's own phone, for them to read. Nobody else gets it."""

    tool: Literal["text_to_phone"]
    args: TextArgs


class CalendarOnPhone(Action):
    """Prepares an entry in the phone calendar. The person reviews and saves it there."""

    tool: Literal["calendar_on_phone"]
    args: EntryArgs


class MusicArgs(Strict):
    wish: Literal["play", "pause", "next", "previous"]
    app: Literal["Spotify", "Music"] | None = Field(
        default=None, description="Leave out if none was named"
    )


class PlayMusic(Action):
    """Goes on with the music that was last heard, pauses it, or skips a song. It cannot choose a
    song, an artist or a playlist."""

    tool: Literal["play_music"]
    args: MusicArgs


class VolumeArgs(Strict):
    wish: Literal["louder", "quieter", "mute", "unmute", "set"]
    percent: int | None = Field(default=None, ge=0, le=100, description="Only with set")

    @model_validator(mode="after")
    def fits(self) -> Self:
        if (self.wish == "set") != (self.percent is not None):
            raise ValueError("percent belongs to set, and set needs it")
        return self


class SetVolume(Action):
    """Changes how loud the Mac is."""

    tool: Literal["set_volume"]
    args: VolumeArgs


class LockMac(Action):
    """Locks the screen of the Mac. Only if the person asks to lock it."""

    can_undo = False

    tool: Literal["lock_mac"]
    args: NoArgs = NoArgs()


# The tools that a request to the two devices can use.
ACTIONS = (
    "open_app",
    "open_link",
    "draft_email",
    "surface_action",
    "find_file",
    "open_file",
    "file_to_phone",
    "text_to_phone",
    "calendar_on_phone",
    "play_music",
    "set_volume",
    "lock_mac",
)
