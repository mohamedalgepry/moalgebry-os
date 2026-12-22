"""The same window in Python, for comparison. Nothing here ships."""
import sys
import time

started = time.monotonic()
import gi

gi.require_version("Gtk", "4.0")
gi.require_version("Adw", "1")
from gi.repository import Adw  # noqa: E402


def on_activate(app):
    window = Adw.ApplicationWindow(
        application=app, title="hello", default_width=900, default_height=600
    )
    window.present()
    print("mapped_ms=%d" % ((time.monotonic() - started) * 1000))
    sys.exit(0)


app = Adw.Application(application_id="org.moalgebry.HelloPy")
app.connect("activate", on_activate)
app.run([])
