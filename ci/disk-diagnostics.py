"""Record the storage-probe context around the installer, in the disposable run.

The installer's disk page intermittently shows the raw Python error "Storage
devices could not be loaded: [Errno 1] Operation not permitted" and no disk.
Its storage inventory runs lsblk unprivileged and asks a pkexec helper for
partition geometry, and only missing-binary and timeout errors are handled, so
a permission error while spawning that helper reaches the page verbatim.

Before the installer flow, record the same probe from three contexts: the
driver process itself, the desktop user through runuser, and the desktop user
through a user service, so the failing context is identified instead of
guessed.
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
    """Print the installer storage probe from each launch context."""
    import subprocess

    Path('/tmp/ci-storage-probe.py').write_text(%r, encoding='utf-8')
    probe = 'PYTHONPATH=/usr/lib/anduinos-installer-beta python3 /tmp/ci-storage-probe.py 2>&1 | tail -20'
    contexts = {
        'driver': ['bash', '-c', probe],
        'runuser': ['runuser', '-u', 'anduinos', '--', 'bash', '-c', probe],
        'user-service': ['runuser', '-u', 'anduinos', '--', 'bash', '-c',
                         'systemd-run --user --wait --pipe --collect --quiet '
                         '--setenv=PYTHONPATH=/usr/lib/anduinos-installer-beta '
                         'python3 /tmp/ci-storage-probe.py 2>&1 | tail -20'],
    }
    for label, command in contexts.items():
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=120)
            print(f'ci-storage-context {label} rc={result.returncode}')
            print((result.stdout or '').strip()[-1200:])
            if result.stderr.strip():
                print('stderr:', result.stderr.strip()[-600:])
        except BaseException as error:
            print(f'ci-storage-context {label} failed:', type(error).__name__, error)
    for label, command in (
        ('identity', ['id']),
        ('privileges', ['bash', '-c', "grep -E 'NoNewPrivs|Seccomp' /proc/self/status"]),
    ):
        try:
            result = subprocess.run(command, capture_output=True, text=True, timeout=60)
            print(f'ci-storage-{label} rc={result.returncode}:',
                  (result.stdout or '').strip()[:400],
                  (result.stderr or '').strip()[:200])
        except BaseException as error:
            print(f'ci-storage-{label} failed:', type(error).__name__, error)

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
