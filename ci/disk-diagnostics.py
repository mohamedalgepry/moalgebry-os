"""Record the storage-probe context around the installer, in the disposable run.

The installer's disk page intermittently shows the raw Python error "Storage
devices could not be loaded: [Errno 1] Operation not permitted" and no disk.
Its storage inventory runs lsblk unprivileged and asks a pkexec helper for
partition geometry, and only missing-binary and timeout errors are handled, so
a permission error while spawning that helper reaches the page verbatim.

Before the installer flow, record the same probe from three contexts: the
driver process itself, the desktop user through runuser, and the desktop user
through a user service, so the failing context is identified instead of
guessed. The record goes to a file inside the guest that the harness retrieves
into the run artifacts, because the driver's stdout is followed by the
accessibility failure dump and earlier probe lines were pushed out of the
captured tail.
"""
from pathlib import Path

PROGRAM = (
    "import traceback\\n"
    "from installer_core.storage_inventory import probe_storage_inventory\\n"
    "try:\\n"
    "    inventory = probe_storage_inventory()\\n"
    "    print('probe-ok', len(getattr(inventory, 'disks', ())))\\n"
    "except BaseException:\\n"
    "    traceback.print_exc()\\n"
)

HELPER = '''

def _ci_storage_context() -> None:
    """Record the installer storage probe from each launch context in a file."""
    import subprocess

    Path('/tmp/ci-storage-probe.py').write_text(%r, encoding='utf-8')
    report = Path('/tmp/anduinos-ci-storage-context.txt')
    lines = []
    probe = (
        'PYTHONPATH=/usr/lib/anduinos-installer-beta '
        'python3 /tmp/ci-storage-probe.py 2>&1 | tail -40'
    )
    contexts = {
        'driver': ['bash', '-c', probe],
        'runuser': ['runuser', '-u', 'anduinos', '--', 'bash', '-c', probe],
        'user-service': ['runuser', '-u', 'anduinos', '--', 'bash', '-c',
                         'systemd-run --user --wait --pipe --collect --quiet '
                         '--setenv=PYTHONPATH=/usr/lib/anduinos-installer-beta '
                         'python3 /tmp/ci-storage-probe.py 2>&1 | tail -40'],
    }
    for label, command in contexts.items():
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=240)
            lines.append('=== context %%s rc=%%s' %% (label, result.returncode))
            lines.append((result.stdout or '').strip()[-3000:])
            if result.stderr.strip():
                lines.append('stderr: ' + result.stderr.strip()[-1000:])
        except BaseException as error:
            lines.append('=== context %%s failed: %%s %%s' %% (label, type(error).__name__, error))
    extra = {
        'identity': ['id'],
        'privileges': ['bash', '-c',
                       "grep -E 'NoNewPrivs|Seccomp|CapEff' /proc/self/status"],
        'logind': ['bash', '-c',
                   'echo XDG_SESSION_ID=${XDG_SESSION_ID:-unset}; '
                   'loginctl list-sessions --no-legend 2>&1 | head -5; '
                   'loginctl show-session "${XDG_SESSION_ID:-0}" -p Active -p Remote '
                   '-p Type -p Service 2>&1 | head -8'],
        'pkexec': ['bash', '-c',
                   'command -v pkexec parted lsblk; '
                   'systemctl is-active polkit 2>&1; '
                   'journalctl -b --no-pager -n 400 2>/dev/null '
                   '| grep -iE "pkexec|polkit|not authorized|dismissed" | tail -15'],
    }
    for label, command in extra.items():
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=120)
            lines.append('=== %%s rc=%%s' %% (label, result.returncode))
            lines.append((result.stdout or '').strip()[:2000])
            if result.stderr.strip():
                lines.append('stderr: ' + result.stderr.strip()[:800])
        except BaseException as error:
            lines.append('=== %%s failed: %%s %%s' %% (label, type(error).__name__, error))
    report.write_text('\\n'.join(lines) + '\\n', encoding='utf-8')
    print('ci-storage-context recorded:', report, len(lines), 'lines')

''' % PROGRAM

path = Path('tests/assertions/guest/ui/main.py')
text = path.read_text(encoding='utf-8')
if '_ci_storage_context' not in text:
    anchor = 'def main() -> int:'
    if text.count(anchor) != 1:
        raise SystemExit('Driver entry point changed')
    text = text.replace(anchor, HELPER.strip() + '\n\n\n' + anchor)
    call = 'install(json.loads(args.config.read_text(encoding="utf-8")), args.evidence)'
    if text.count(call) != 1:
        raise SystemExit('Driver install dispatch changed')
    text = text.replace(
        call,
        '_ci_storage_context()\n            ' + call,
    )
    compile(text, str(path), 'exec')
    path.write_text(text, encoding='utf-8')
    print('Storage context probe enabled for this disposable run.')

# Retrieve the probe record as a file. The driver's stdout is followed by the
# accessibility failure dump, which pushes earlier lines out of the tail the
# harness prints, so the record has to travel as an artifact of its own.
phases = Path('tests/business/install/phases.py')
source = phases.read_text(encoding='utf-8')
if 'storage-context.txt' not in source:
    retrieve = '''        _retrieve_file(
            vm.serial,
            "/tmp/anduinos-installer-ui.stdout",
            artifacts / "installer-ui.stdout",
        )'''
    if source.count(retrieve) != 1:
        raise SystemExit('Installer driver retrieval anchor changed')
    source = source.replace(
        retrieve,
        retrieve + '''
        _retrieve_file(
            vm.serial,
            "/tmp/anduinos-ci-storage-context.txt",
            artifacts / "storage-context.txt",
        )''',
    )
    compile(source, str(phases), 'exec')
    phases.write_text(source, encoding='utf-8')
    print('Storage context retrieval enabled for this disposable run.')
