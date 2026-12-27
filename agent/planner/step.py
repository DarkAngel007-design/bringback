"""What all steps have in common."""

from enum import StrEnum
from typing import ClassVar

from pydantic import BaseModel, ConfigDict, Field


class Kind(StrEnum):
    """What a step reads or makes."""

    FILES = "files"
    TEXT = "text"
    ROWS = "rows"
    NOTHING = "nothing"


class Strict(BaseModel):
    """Refuses unknown fields, and cannot be changed once made."""

    model_config = ConfigDict(extra="forbid", frozen=True)


class NoArgs(Strict):
    """For tools without settings."""


class BaseStep(Strict):
    """What every step has. `reads` and `makes` are ours, and the model never sees them."""

    reads: ClassVar[Kind]
    makes: ClassVar[Kind]

    id: str = Field(pattern=r"^s[1-9][0-9]?$", description="s1, s2 and so on")
    tool: str
    inputs: tuple[str, ...] = Field(
        min_length=1, description="IDs of files, or of earlier steps whose result this step reads"
    )
