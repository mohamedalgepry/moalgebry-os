"""Record the storage-probe context around the installer, in the disposable run.

The installer's disk page intermittently shows the raw Python error "Storage
devices could not be loaded: [Errno 1] Operation not permitted" and no disk.
Its storage inventory runs lsblk unprivileged and asks a pkexec helper for
partition geometry, and only missing-binary and timeout errors are handled, so
a permission error while spawning that helper reaches the page verbatim.

Before the installer flow, run the same probe from the contexts that can differ:
the driver process as it stands, the same process with the live user's logind
session environment, and a transient user service. Each context also asks pkexec
for a no-op so a refusal is recorded where it happens. The record goes to a file
inside the guest that the harness retrieves into the run artifacts, because the
driver's stdout is followed by the accessibility failure dump and earlier probe
lines were pushed out of the captured tail.

The first attempt at this recorded a probe script whose newlines were written as
literal backslash-n, so every context failed with SyntaxError, and it used the
user name "anduinos" while the live user is "live", so the two switched contexts
failed before running anything. The program is now built from a line list and
the live user is read from the running system.
"""
from pathlib import Path

PROGRAM_LINES = (
    "import traceback",
    "from installer_core.storage_inventory import probe_storage_inventory",
    "try:",
    "    inventory = probe_storage_inventory()",
    "    print('probe-ok', len(getattr(inventory, 'disks', ())))",
    "except BaseException:",
    "    traceback.print_exc()",
)

INSTALLER_CONTEXT_LINES = (
    'for dir in /proc/[0-9]*; do',
    '    args=$(tr "\\0" " " < "$dir/cmdline" 2>/dev/null)',
    '    case "$args" in *anduinos-installer-beta*) ;; *) continue ;; esac',
    '    pid=${dir#/proc/}',
    '    ppid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d " ")',
    '    echo "--- pid $pid parent=$ppid parent_comm=$(ps -o comm= -p "$ppid" 2>/dev/null)"',
    '    tr "\\0" "\\n" < "$dir/environ" 2>/dev/null | grep -E "^(XDG_SESSION_ID|XDG_RUNTIME_DIR|DBUS_SESSION_BUS_ADDRESS)="',
    '    grep -E "CapEff|NoNewPrivs|Seccomp:" "$dir/status" 2>/dev/null',
    'done',
)

HELPER = '''

def _ci_storage_context() -> None:
    """Record the installer storage probe from each launch context in a file."""
    import os
    import subprocess

    program = %r
    installer_context = %r
    Path('/tmp/ci-storage-probe.py').write_text(program, encoding='utf-8')
    report = Path('/tmp/anduinos-ci-storage-context.txt')
    lines = []
    probe = (
        'PYTHONPATH=/usr/lib/anduinos-installer-beta '
        'python3 /tmp/ci-storage-probe.py 2>&1 | tail -40'
    )
    # A no-op through pkexec: the same authorization path the partition-geometry
    # helper takes, with nothing else that could fail first.
    pkexec_probe = 'pkexec --disable-internal-agent /bin/true; echo pkexec-rc=$?'

    session = {}
    try:
        listing = subprocess.run(['loginctl', 'list-sessions', '--no-legend'],
                                 capture_output=True, text=True, timeout=60)
        for row in listing.stdout.splitlines():
            fields = row.split()
            if len(fields) >= 3 and fields[2] == %r:
                session = {'XDG_SESSION_ID': fields[0]}
                break
    except BaseException as error:
        lines.append('=== session lookup failed: %%s %%s' %% (type(error).__name__, error))

    runtime = '/run/user/%%d' %% os.getuid()
    session_env = dict(os.environ)
    session_env.update(session)
    session_env['XDG_RUNTIME_DIR'] = runtime
    session_env['DBUS_SESSION_BUS_ADDRESS'] = 'unix:path=%%s/bus' %% runtime

    contexts = [
        ('driver', ['bash', '-c', probe + '; ' + pkexec_probe], None),
        ('driver-session-env', ['bash', '-c', probe + '; ' + pkexec_probe], session_env),
        ('user-service', ['bash', '-c',
                          'systemd-run --user --wait --pipe --collect --quiet '
                          '--setenv=PYTHONPATH=/usr/lib/anduinos-installer-beta '
                          'python3 /tmp/ci-storage-probe.py 2>&1 | tail -40'], session_env),
    ]
    for label, command, environment in contexts:
        try:
            result = subprocess.run(command, capture_output=True, text=True,
                                    timeout=240, env=environment)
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
                   'echo XDG_RUNTIME_DIR=${XDG_RUNTIME_DIR:-unset}; '
                   'loginctl list-sessions --no-legend 2>&1 | head -5; '
                   'loginctl show-session "${XDG_SESSION_ID:-0}" -p Active -p Remote '
                   '-p Type -p Service 2>&1 | head -8'],
        # The disk page failure is a property of the installer's own process, so
        # record who started it and what session context it actually has.
        'installer-process': ['bash', '-c', installer_context],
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

'''

path = Path('tests/assertions/guest/ui/main.py')
text = path.read_text(encoding='utf-8')
live_user = 'live'
program = '\n'.join(PROGRAM_LINES) + '\n'
helper = HELPER % (program, '\n'.join(INSTALLER_CONTEXT_LINES) + '\n', live_user)
if '_ci_storage_context' not in text:
    anchor = 'def main() -> int:'
    if text.count(anchor) != 1:
        raise SystemExit('Driver entry point changed')
    text = text.replace(anchor, helper.strip() + '\n\n\n' + anchor)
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

# The probe program must be valid Python in its own right; the previous attempt
# wrote escaped newlines and every context died with SyntaxError.
compile(program, 'ci-storage-probe.py', 'exec')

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
