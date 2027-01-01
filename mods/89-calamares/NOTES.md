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
