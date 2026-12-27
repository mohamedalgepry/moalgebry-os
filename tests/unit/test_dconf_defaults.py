"""The theme defaults have to survive dconf before they reach an image."""

from __future__ import annotations

import os
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
sys.path.insert(0, str(ROOT))

from framework.dconf import problems  # noqa: E402

RENDER = ROOT / "mods/91-theme/files/render-theme-dconf.sh"


def render(environment: dict[str, str]) -> str:
    completed = subprocess.run(
        ("bash", str(RENDER)),
        text=True,
        capture_output=True,
        check=True,
        env={**os.environ, **environment},
    )
    return completed.stdout


def problems_text(text: str) -> list[str]:
    return written(text)


def written(text: str) -> list[str]:
    with tempfile.TemporaryDirectory() as directory:
        (Path(directory) / "91-moalgebry-theme").write_text(text, encoding="utf-8")
        return problems(Path(directory))


class ThemeDefaultsTests(unittest.TestCase):
    def test_the_shipped_defaults_are_a_valid_key_file(self) -> None:
        self.assertEqual([], written(render({})))

    def test_the_mac_look_defaults_are_a_valid_key_file(self) -> None:
        # The Mac-shaped look empties the pinned list and hides the dock, which is
        # exactly where the two bad lines came from.
        text = render(
            {
                "MOALGEBRY_FAVOURITES": "@as []",
                "MOALGEBRY_DOCK_AUTOHIDE": "true",
                "MOALGEBRY_SHELL_ENABLED_LINE": "enabled-extensions=['dash-to-dock@micxgx.gmail.com']",
            }
        )
        self.assertIn("favorite-apps=@as []", text)
        self.assertEqual([], written(text))

    def test_an_untyped_empty_array_is_rejected(self) -> None:
        # This shipped once: dconf cannot infer a type from [] and drops the file.
        # The value is taken from the rendered text rather than written out here, so
        # changing what the panel pins does not quietly turn this test into a test of
        # nothing: it did exactly that when the pinned list stopped being Firefox.
        text = render({})
        line = next(row for row in text.splitlines() if row.startswith("favorite-apps="))
        broken = text.replace(line, "favorite-apps=[]")
        self.assertNotEqual(text, broken)
        self.assertIn("favorite-apps=[", line)
        self.assertEqual(1, len(problems_text(broken)))
        self.assertTrue(any("empty array" in problem for problem in written(broken)))

    def test_a_stray_quote_after_a_value_is_rejected(self) -> None:
        # This shipped too: the quote made the value "false'" and the file was lost.
        broken = render({}).replace(
            "autohide-in-fullscreen=false", "autohide-in-fullscreen=false'"
        )
        self.assertTrue(
            any("unbalanced quote" in problem for problem in written(broken))
        )


if __name__ == "__main__":
    unittest.main()
