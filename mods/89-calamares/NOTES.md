# Installer notes

Things that cost a run to learn, kept next to the code they govern.

## The colours live in `stylesheet.qss`, not in a branding key

Calamares 3.3.14 reads `stylesheet.qss` from the branding directory by name
(`Branding::stylesheet()` in `src/libcalamaresui/Branding.cpp`). A `stylesheet:`
key in `branding.desc` is ignored, so a sheet named there is never applied. The
first live frames showed exactly that: a dark sidebar and a white page, because
only the rules already in `stylesheet.qss` were ever loaded.

## The welcome page is the widget one

`welcome.conf` sets `welcomeStyleQml: false`. With Calamares' QML welcome the page
is painted by Calamares' own engine, which the branding sheet never reaches, and
its footer buttons come from a catalogue that is not shipped on Ubuntu. The widget
welcome is styled by the sheet and its buttons are Calamares' own strings, which
the Arabic catalogue does translate.

## The launcher carries the session's theme

`/usr/local/bin/moalgebry-installer` reads `gtk-theme` from the session user's
dconf over their own bus, exports `GTK_THEME` and `QT_QPA_PLATFORMTHEME=gtk3`, and
then starts the installer. Without it Qt falls back to its light default and GNOME
draws a light title bar over the dark window. If the theme cannot be read the
launcher uses the dark theme this image ships and starts the installer anyway: an
installer that runs matters more than a title bar. `--print-theme` answers what it
would use without starting anything.

## Deferred: the timezone map is light

The map on the location page is `images/bg.png` plus `images/timezone_*.png`,
compiled into the locale module's own resources (`locale.qrc` inside
`libcalamares_viewmodule_locale.so`). No `locale.conf` key changes it. Making it
dark means rebuilding that module with new images, or patching the binary's
resources, and repeating it on every Calamares upgrade from Ubuntu. **Decision
(1 January 2027, from main): not now.** A light world map is what maps look like;
the complaint that started this work was a white page in the middle of a dark
installer. Revisit only if someone opens the installer and says the map itself is
the problem.

## Translation work is separate from the theme

The Arabic catalogue is complete for the widget UI, but these are still Latin or
wrong on screen: `...Change` on the location page, `About`, `OK` in the About
dialog, and "المحال" for Location (should be "الموقع" or "المحل"). Calamares loads
a catalogue from `/usr/share/calamares/lang/` before its built-in one
(`Retranslator.cpp`: `appDataDir() + "/lang/" + prefix + locale`), which is a
supported place to ship a corrected catalogue. Scheduled after 0.15.

## Known limit: a right-to-left run photographs one page, on purpose

The interactive install gate runs in an English session. In a right-to-left
session the footer's mnemonics are Arabic letters, so `Alt+N` and `Alt+I` reach
nothing, and the two routes that were tried both failed in ways worth remembering:

- A click at a point taken from the window's corner landed in the **location
  page's map** and dragged the timezone pin to Antananarivo (run 53191646818). Six
  presses, six map clicks, the installer never left the page - and the walk said
  nothing, because a press makes no claim.
- Tab then space presses whatever holds the focus, and the space bar **toggles a
  checkbox**. The drivers and partition pages are full of them, so a run could
  change what it installs while claiming to test it.

So `ci/plain-install.py` stops as soon as it sees a right-to-left session, prints
`page <name>: right-to-left session, visual check only - nothing is pressed`, and
the run ends with a message that says it was a visual check. That is deliberate,
not a skipped test: per-page Arabic frames need AT-SPI (stopped for now) or a
press that cannot change an answer, and neither exists yet. The Arabic pages that
matter for 0.15 - the welcome page and the location page - were photographed in
run 53190350509.

## The desktop icons are turned on at every login, on purpose

`/usr/local/bin/moalgebry-desktop-trust` runs from an autostart entry in every
session. It does two things, and both are deliberate:

- It enables `ding@rastersoft.com`. The extension was installed and in the dconf
  defaults and still not running, because this image's user database carried an
  `enabled-extensions` list written before it was in those defaults, and a user
  value beats a system default. Without the icons the installer's launcher sits in
  `~/Desktop` as a file nothing draws - which is what run 53246186240's frames show.
- It marks that launcher `metadata::trusted`, which GNOME keeps in the user's gvfs
  metadata; a build has no bus and no metadata daemon to write it through.

**Known consequence:** a person who turns the desktop icons off will find them back
after their next login. Nobody has asked to keep them off, and an image whose only
desktop icon cannot be seen is worse. If that changes, the enable belongs in the
first-login setup instead of in an entry that runs every session.

### The desktop icons are still not drawn: deferred to 0.15.1

Three attempts, none of them drew an icon on the desktop:

1. **The default look's enabled list** (`render-theme-dconf.sh`) was empty and now
   names `ding@rastersoft.com`. No effect: this image's user database already held
   an `enabled-extensions` value, and a user value beats a system default.
2. **`gnome-extensions enable ding@rastersoft.com`** from the session autostart
   script. No effect, and its error went to `/dev/null`, which cost three runs
   before anyone could see that it had done nothing.
3. **Writing `org.gnome.shell enabled-extensions` with `gsettings`** in the same
   script, with the resulting value logged to the journal. Run 53265674636 read
   back the same four names, and the journal carries no
   `moalgebry-desktop-trust:` line at all - so the script itself is not running,
   which is the thing to check first next time.

What is known for certain: the launcher file is on the live user's desktop
(`ls -l /home/live/Desktop` prints it, owned by `live`, 0755), the extension is
installed, and nothing draws either. Next step is to find out whether the autostart
entry is installed and executed at all - a marker file it writes on every run
answers that in one run, without a frame.

0.15 shipped without the desktop icon; the release notes do not claim it.
