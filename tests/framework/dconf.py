"""Check dconf key files before an image is built from them.

dconf rejects a key file whole when one line is wrong, and the desktop then falls
back to GNOME's own defaults: the image builds, boots, and quietly ignores every
setting in the file. Two such lines shipped before this existed, so the check runs
in the build and here, over the same generated text.
"""

from __future__ import annotations

import shutil
import subprocess
import tempfile
from pathlib import Path


def _structural_problems(text: str, name: str) -> list[str]:
    """The rules dconf enforces, written out so they can run without dconf."""

    problems: list[str] = []
    in_group = False
    for number, line in enumerate(text.splitlines(), start=1):
        stripped = line.strip()
        if not stripped or stripped.startswith("#"):
            continue
        if stripped.startswith("["):
            if not stripped.endswith("]"):
                problems.append(f"{name}:{number}: group header is not closed: {stripped}")
            in_group = True
            continue
        if not in_group:
            problems.append(f"{name}:{number}: a key outside any group: {stripped}")
            continue
        if "=" not in stripped:
            problems.append(f"{name}:{number}: not a key-value pair: {stripped}")
            continue
        key, _, value = stripped.partition("=")
        if not key.strip():
            problems.append(f"{name}:{number}: a value with no key: {stripped}")
        if value.count("'") % 2 == 1:
            problems.append(f"{name}:{number}: an unbalanced quote in the value: {value}")
        # dconf cannot infer the type of an empty array; it has to be written with
        # one, as @as [] for a list of strings.
        if value.strip() == "[]":
            problems.append(
                f"{name}:{number}: an empty array with no type, write @as [] instead"
            )
    return problems


def problems(directory: Path) -> list[str]:
    """Everything wrong with the key files in a directory, or an empty list."""

    dconf = shutil.which("dconf")
    structural: list[str] = []
    for path in sorted(Path(directory).glob("*")):
        if path.is_file():
            structural.extend(_structural_problems(path.read_text(encoding="utf-8"), path.name))
    if dconf is None:
        return structural
    with tempfile.TemporaryDirectory() as workspace:
        compiled = subprocess.run(
            (dconf, "compile", str(Path(workspace) / "db"), str(directory)),
            text=True,
            capture_output=True,
            check=False,
        )
        reported = [
            line
            for line in (compiled.stdout + compiled.stderr).splitlines()
            if line.strip()
        ]
    return structural + reported
