"""Makes a PDF from notes, with the photos they come from at the end.

The layout is done by a small Swift program, `write-pdf`.
"""

import base64
import json
from collections.abc import Sequence
from dataclasses import asdict
from pathlib import Path
from typing import Literal, Self

from pydantic import BaseModel, ConfigDict, Field, ValidationError, model_validator

from agent.tools.copy_page import Page
from agent.tools.drawings import FENCE
from agent.tools.helper import ToolError, run_helper

SECONDS = 60


class PdfError(ToolError):
    """The PDF could not be made."""


class Output(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True)

    v: Literal[1]
    pages: int | None = Field(default=None, ge=1)
    error: str | None = None

    @model_validator(mode="after")
    def has_pages_or_an_error(self) -> Self:
        if (self.pages is None) == (self.error is None):
            raise ValueError("expected either pages or an error")
        return self


def as_document(text: str, title: str) -> dict[str, object]:
    """Read the few Markdown marks that `write_notes` uses. Everything else is a paragraph.

    `title` is used if the text has none of its own.
    """
    found = None
    blocks: list[dict[str, str]] = []
    drawing: list[str] | None = None
    for raw in text.splitlines():
        line = raw.strip()
        if line == FENCE:
            if drawing:
                blocks.append({"kind": "drawing", "text": "\n".join(drawing)})
            drawing = [] if drawing is None else None
        elif drawing is not None:
            drawing.append(raw.rstrip())
        elif line.startswith("# ") and found is None and not blocks:
            found = line[2:].strip()
        elif line.startswith("## "):
            blocks.append({"kind": "heading", "text": line[3:].strip()})
        elif line.startswith("- "):
            blocks.append({"kind": "point", "text": line[2:].strip()})
        elif line:
            blocks.append({"kind": "paragraph", "text": line})
    if drawing:  # the end mark is missing
        blocks.append({"kind": "drawing", "text": "\n".join(drawing)})
    return {"title": found or title, "blocks": blocks}


def make_pdf(text: str, file: Path, photos: Sequence[bytes] = ()) -> int:
    """Write `text` to a new PDF and return the number of pages. It never replaces a file.

    Each of `photos`, a JPEG, gets a page of its own after the text. Reading loses drawings and
    makes mistakes, and this way the person can always compare.

    The caller must already have checked that `file` is inside the job folder.
    """
    if not text.strip():
        raise PdfError("There is nothing to put in the PDF.")
    file = file.resolve()
    return _write({**as_document(text, file.stem), "photos": _in_base64(photos)}, file)


def make_copy(pages: Sequence[Page], file: Path) -> int:
    """Write a new PDF that shows these pages as they look, followed by the photos themselves."""
    photos = _in_base64([page.jpeg for page in pages])
    copies = [
        {
            "photo": photo,
            "pieces": [asdict(piece) for piece in page.pieces],
            "keep": page.keep,
        }
        for photo, page in zip(photos, pages, strict=True)
    ]
    file = file.resolve()
    return _write({"title": file.stem, "blocks": [], "copies": copies, "photos": photos}, file)


def _in_base64(photos: Sequence[bytes]) -> list[str]:
    return [base64.b64encode(photo).decode() for photo in photos]


def _write(content: dict[str, object], file: Path) -> int:
    document = json.dumps(content).encode()
    answer = run_helper("write-pdf", [str(file)], seconds=SECONDS, send=document)
    try:
        output = Output.model_validate_json(answer)
    except ValidationError as error:
        raise PdfError("The program that makes PDFs gave a broken answer.") from error
    if output.pages is None:
        raise PdfError(output.error or "The PDF could not be written.")
    if not file.is_file() or not file.read_bytes().startswith(b"%PDF-"):
        raise PdfError("The PDF was not written.")
    return output.pages
