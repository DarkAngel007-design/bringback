"""The files a job works on."""

import mimetypes
from collections.abc import Sequence
from pathlib import Path

from pydantic import BaseModel, ConfigDict

# Python does not know these two on every system, and phones use them all the time.
mimetypes.add_type("image/heic", ".heic")
mimetypes.add_type("image/heif", ".heif")


class JobFile(BaseModel):
    model_config = ConfigDict(extra="forbid", frozen=True)

    id: str
    path: Path
    media_type: str
    size: int

    @property
    def name(self) -> str:
        return self.path.name

    @property
    def is_photo(self) -> bool:
        return self.media_type.startswith("image/")


def collect(names: Sequence[str]) -> list[JobFile]:
    """The files that were named, and the ones inside folders that were named, in order.

    Raises FileNotFoundError for a name that does not exist.
    """
    paths: list[Path] = []
    for path in map(Path, names):
        if path.is_dir():
            inside = (file for file in path.iterdir() if file.is_file())
            paths += sorted(file for file in inside if not file.name.startswith("."))
        elif path.is_file():
            paths.append(path)
        else:
            raise FileNotFoundError(path)
    return [
        JobFile(
            id=f"file_{number:02}",
            path=path.resolve(),
            media_type=mimetypes.guess_type(path.name)[0] or "application/octet-stream",
            size=path.stat().st_size,
        )
        for number, path in enumerate(paths, start=1)
    ]


def free_name(folder: Path, name: str) -> Path:
    """`name` in this folder, or "notes 2.pdf" and so on if it is taken."""
    wanted = Path(name)
    file, number = folder / name, 1
    while file.exists():
        number += 1
        file = folder / f"{wanted.stem} {number}{wanted.suffix}"
    return file
