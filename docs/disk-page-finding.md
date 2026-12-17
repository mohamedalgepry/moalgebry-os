# The vendor installer's disk-page failure: what was measured

Recorded 2026-12-14 from the upstream-line CI runs, so the plain-Ubuntu work
does not have to re-derive it. That upstream line is frozen at a43611d.

## What the user sees

The installer's disk page shows "Storage devices could not be loaded:
[Errno 1] Operation not permitted" and no selectable disk, so the acceptance
driver fails with "No actionable install target disk appeared". In one run the
control variant listed /dev/vda with no partition table and "partition details
unavailable" while the replacement listed no device at all, so the unprivileged
lsblk half works and the privileged partition-geometry half does not.

## What was measured (run 49309570953, commit a43611d)

- Two installer processes existed: one started by the test driver (parent
  python3) and one started by systemd as a user service (parent systemd). Neither
  carried XDG_SESSION_ID; both had only XDG_RUNTIME_DIR and the session bus
  address. logind showed the live user's session on tty2 separately from the
  user manager.
- The same storage probe run directly from the driver blocked inside
  `pkexec --disable-internal-agent` until the 240 s timeout.
- The same probe run as a transient user service returned "probe-ok 1": it
  found the disk.
- One earlier run's guest journal contains a successful pkexec
  ("session opened for user root by live"), so pkexec is not refused outright;
  the failure is context-dependent, not a flat denial.

## What follows

The probe itself is fine. The context it runs in decides the outcome, and the
only context observed to work is a user service under the user manager. That is
the evidence behind launching any installer from inside the live session rather
than from a session-less parent.

## What this means for the plain-Ubuntu base

The vendor installer asks pkexec for partition geometry. Calamares does not:
its partition module drives KPMcore as root inside the live session. So this
specific failure is unlikely to follow us across, but that is a prediction, not
a measurement, until a Calamares disk page lists the disposable disk in CI.
