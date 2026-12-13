"""Capture the installed desktop for the review, in the disposable checkout.

The harness stops before its graphical exercises when an installed-system
contract fails, so the desktop, application grid, Settings and About pages are
never reached even though the install and the boot from the installed disk did
pass. When CI_DESKTOP_CAPTURE=1, log in once right after that boot, record the
frames the review asked for, and end the session again so the later checks see
the same greeter state. Capture failures are printed and never change an
acceptance result.

The host's own QEMU screendump keeps returning the greeter's scanout after the
user session starts, so the session captures itself through the GNOME Shell
screenshot interface and the harness retrieves the PNG it wrote. That is the
same mechanism the harness already uses for its screenshot-shortcut check.
"""
from pathlib import Path

path = Path('tests/business/install/phases.py')
text = path.read_text(encoding='utf-8')
if '_ci_capture_in_session' in text:
    raise SystemExit(0)

anchor = '''        if scenario.boot_entry_loss:
            with self._check(scenario, "boot.uefi-entry-loss-recovery"):'''

helper = '''def _ci_capture_in_session(vm, artifacts: Path, user: str, label: str) -> bool:
    """Capture the screen from inside the session and retrieve the PNG."""
    remote = f"/home/{user}/ci-capture-{label}.png"
    local = artifacts / f"ci-desktop-{label}.png"
    local.unlink(missing_ok=True)
    command = _desktop_command(
        user,
        (
            "gdbus",
            "call",
            "--session",
            "--timeout=60",
            "--dest",
            "org.gnome.Shell.Screenshot",
            "--object-path",
            "/org/gnome/Shell/Screenshot",
            "--method",
            "org.gnome.Shell.Screenshot.Screenshot",
            "false",
            "false",
            remote,
        ),
    )
    result = vm.serial.run(
        "rm -f " + remote + "\\n" + command, timeout=180, check=False
    )
    print(
        f"in-session capture {label} rc={result.returncode}:",
        (result.stdout or '').strip()[-300:],
        (result.stderr or '').strip()[-300:],
    )
    _retrieve_file(vm.serial, remote, local)
    if not local.is_file():
        print(f"in-session capture {label}: no file retrieved")
        return False
    data = local.read_bytes()
    if len(data) <= 1024 or data[:8] != b"\\x89PNG\\r\\n\\x1a\\n":
        print(f"in-session capture {label}: not a usable PNG ({len(data)} bytes)")
        return False
    print(f"in-session capture {label}: {len(data)} bytes, PNG signature ok")
    return True


'''

block = '''        if os.environ.get("CI_DESKTOP_CAPTURE") == "1":
            # Review captures only; every acceptance result stays untouched.
            try:
                self.status(scenario.id, "Capturing the installed desktop for review")
                user = self.defaults.username
                time.sleep(5)
                vm.screenshot("ci-desktop-00-greeter")
                _login_gdm(
                    vm,
                    user,
                    self.defaults.password,
                    timeout=180,
                )
                # The greeter can keep the foreground VT after the user session
                # starts, which would photograph the login screen.
                switch = vm.serial.run(
                    "set -eu; user=" + user + "; "
                    'sid=$(loginctl list-sessions --no-legend | awk -v u="$user" '
                    "'$3==u {print $1; exit}'); "
                    'test -n "$sid"; '
                    'vt=$(loginctl show-session "$sid" -p VTNr --value); '
                    'test -n "$vt"; chvt "$vt"; '
                    'echo "session=$sid vt=$vt active="$(loginctl show-session '
                    '"$sid" -p Active --value)',
                    timeout=60,
                    check=False,
                )
                print("desktop-vt:", switch.stdout.strip()[-400:])
                time.sleep(8)
                captured = {}
                captured["01-desktop"] = _ci_capture_in_session(
                    vm, artifacts, user, "01-desktop"
                )
                vm.qmp.send_key("meta_l-a")
                time.sleep(4)
                captured["02-app-grid"] = _ci_capture_in_session(
                    vm, artifacts, user, "02-app-grid"
                )
                vm.qmp.send_key("esc")
                for sequence, title, command in (
                    ("03", "settings", ("gnome-control-center",)),
                    ("04", "system-about", ("gnome-control-center", "system", "about")),
                    ("05", "emblem-file", ("xdg-open", "/usr/share/pixmaps/ubuntu-logo.svg")),
                ):
                    try:
                        vm.serial.run(
                            _desktop_command(
                                user,
                                ("systemd-run", "--user", "--collect", "--quiet", *command),
                            ),
                            timeout=120,
                        )
                        time.sleep(6)
                        captured[f"{sequence}-{title}"] = _ci_capture_in_session(
                            vm, artifacts, user, f"{sequence}-{title}"
                        )
                    except (ProtocolError, TestFailure, OSError) as error:
                        print(f"Capture unavailable for {title}: {type(error).__name__}")
                    finally:
                        vm.qmp.send_key("alt-f4")
                        time.sleep(2)
                print("in-session captures:", captured)
                probe = vm.serial.run(
                    "set -eu; "
                    "dpkg-divert --list /usr/share/pixmaps/ubuntu-logo.svg || true; "
                    "readlink -f /usr/share/pixmaps/ubuntu-logo.svg; "
                    "echo '--- references to the emblem asset:'; "
                    "grep -rl --include='*.desktop' --include='*.css' --include='*.xml' "
                    "--include='*.svg' --include='*.conf' 'ubuntu-logo' /usr/share /etc "
                    "2>/dev/null | head -20; "
                    "echo '--- moalgebry icon references:'; "
                    "grep -rl 'moalgebry' /usr/share/applications /usr/share/gnome-shell "
                    "/usr/share/pixmaps /etc 2>/dev/null | head -10",
                    timeout=120,
                    check=False,
                )
                print("emblem-probe:", probe.stdout[-4000:])
                vm.serial.run(
                    f"loginctl terminate-user {user}",
                    timeout=60,
                    check=False,
                )
                time.sleep(5)
            except (ProtocolError, TestFailure, OSError) as error:
                print(f"Desktop capture stopped: {type(error).__name__}: {error}")
''' + anchor

if text.count(anchor) != 1:
    raise SystemExit('Installed-boot anchor changed in phases.py')
text = text.replace(anchor, block)
# The helper is defined at module level, after the imports.
helper_anchor = 'class InstallationPhases:'
if text.count(helper_anchor) != 1:
    raise SystemExit('Phase class anchor changed in phases.py')
text = text.replace(helper_anchor, helper + helper_anchor)
compile(text, str(path), 'exec')
path.write_text(text, encoding='utf-8')
print('Desktop capture enabled for this disposable run.')
