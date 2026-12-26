"""Photos in, notes PDF out.

    uv run python -m agent.notes photo1.jpg photo2.jpg
    uv run python -m agent.notes a-folder-of-photos

This always takes the same three steps. It will be replaced by the planner and the job runner,
which choose the steps and ask for approval first.
"""

import asyncio
import sys
from collections.abc import Sequence
from pathlib import Path

from pydantic_ai.models import Model

from agent.model import local_model
from agent.tools.helper import ToolError
from agent.tools.make_pdf import make_pdf
from agent.tools.ocr_image import ocr_image
from agent.tools.write_notes import write_notes

PHOTO_ENDINGS = {".jpg", ".jpeg", ".png", ".heic", ".heif", ".tif", ".tiff", ".webp"}


def find_photos(names: Sequence[str]) -> list[Path]:
    """The photos that were named, and the ones inside folders that were named, in order."""
    photos: list[Path] = []
    for path in map(Path, names):
        if path.is_dir():
            inside = (file for file in path.iterdir() if file.suffix.lower() in PHOTO_ENDINGS)
            photos += sorted(file for file in inside if not file.name.startswith("."))
        else:
            photos.append(path)
    return photos


def free_name(folder: Path) -> Path:
    """notes.pdf, or notes 2.pdf if that is taken, and so on."""
    number = 1
    while (file := folder / ("notes.pdf" if number == 1 else f"notes {number}.pdf")).exists():
        number += 1
    return file


async def make_notes(photos: Sequence[Path], file: Path, model: Model) -> list[str]:
    """Write the PDF. Returns what the person should know, such as photos that could not be read."""
    if not photos:
        raise ToolError("There are no photos here.")
    read = ocr_image(photos)
    remarks = [f"{Path(photo.file).name}: {photo.error}" for photo in read if photo.error]
    empty = [Path(photo.file).name for photo in read if photo.text == ""]
    remarks += [f"{name}: No text was found." for name in empty]
    notes = await write_notes([photo.text for photo in read if photo.text], model)
    make_pdf(notes, file)
    return remarks


def main() -> None:
    file = free_name(Path.cwd())
    try:
        photos = find_photos(sys.argv[1:])
        print(f"Making notes from {len(photos)} photos. This can take a minute.", flush=True)
        for remark in asyncio.run(make_notes(photos, file, local_model())):
            print(remark)
    except ToolError as error:
        raise SystemExit(str(error)) from None
    print(f"Done: {file}")


if __name__ == "__main__":
    main()
