"""Both apps and the changelog name the same version, or testers can't say which one they have."""

import re
from pathlib import Path

import pytest

ROOT = Path(__file__).parents[2]


def newest_in_changelog() -> str:
    found = re.search(r"^## (\d\S*), \d{4}-\d\d-\d\d$", (ROOT / "CHANGELOG.md").read_text(), re.M)
    assert found, "The changelog names no version"
    return found[1]


def build_number(version: str) -> int:
    """Goes up with every version, because Android refuses an app with a lower one."""
    found = re.fullmatch(r"(\d+)\.(\d{1,2})\.(\d{1,2})(?:-beta\.([1-9]\d?))?", version)
    assert found, f"{version} is not like 0.1.0 or 0.1.0-beta.2"
    major, minor, patch = (int(part) for part in found.groups()[:3])
    # The finished version comes after all of its betas.
    beta = int(found[4]) if found[4] else 99
    assert beta < 99 or not found[4], "Only 98 betas fit"
    return ((major * 100 + minor) * 100 + patch) * 100 + beta


@pytest.mark.parametrize(
    ("file", "name", "number", "times"),
    [
        ("android/app/build.gradle.kts", r'versionName = "(.+)"', r"versionCode = (\d+)", 1),
        (
            "mac/Bringback.xcodeproj/project.pbxproj",
            r'MARKETING_VERSION = "?([^";]+)"?;',
            r"CURRENT_PROJECT_VERSION = (\d+);",
            2,
        ),
    ],
)
def test_the_app_has_the_version_in_the_changelog(
    file: str, name: str, number: str, times: int
) -> None:
    text = (ROOT / file).read_text()
    version = newest_in_changelog()
    assert re.findall(name, text) == [version] * times
    assert re.findall(number, text) == [str(build_number(version))] * times


def test_the_build_number_always_goes_up() -> None:
    versions = ["0.1.0-beta.2", "0.1.0-beta.10", "0.1.0", "0.1.1-beta.1", "0.2.0", "1.0.0-beta.1"]
    numbers = [build_number(version) for version in versions]
    assert numbers == sorted(set(numbers))
