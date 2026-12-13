"""Use the installer's own rescan control when the disk page comes up empty.

Four of seven runs stopped on the disk page with "Storage devices could not be
loaded: [Errno 1] Operation not permitted" and no disk card, while other runs
with the same image passed. A user meets the same page and presses its rescan
button, so the disposable harness does the same, at most a few times, and the
install must still complete and boot. Nothing else about acceptance changes.
"""
from pathlib import Path

path = Path('tests/assertions/guest/ui/installer.py')
text = path.read_text(encoding='utf-8')
if '_ci_rescan_storage' in text:
    raise SystemExit(0)

helper = '''_CI_RESCAN_NAMES = (
    "Rescan storage",
    "重新扫描存储",
    "重新掃描儲存",
)
_ci_rescan_state = {"count": 0, "ticks": 0}


def _ci_rescan_storage() -> None:
    """Press the disk page's own rescan button when it is showing."""
    _ci_rescan_state["ticks"] += 1
    if _ci_rescan_state["count"] >= 4 or _ci_rescan_state["ticks"] % 40:
        return
    for item in visible_nodes():
        if name(item) in _CI_RESCAN_NAMES and role(item) in {"button", "push button"}:
            _ci_rescan_state["count"] += 1
            event("ci-rescan-storage", attempt=_ci_rescan_state["count"])
            perform_action(item, 0)
            time.sleep(2)
            return


'''

anchor = 'def assert_automatic_disk_layout('
if text.count(anchor) != 1:
    raise SystemExit('Disk page function changed')
text = text.replace(anchor, helper + anchor)

loop_anchor = '''        if disk_target is None:
            time.sleep(0.5)
    if disk_node is None or disk_target is None:'''
replacement = '''        if disk_target is None:
            _ci_rescan_storage()
            time.sleep(0.5)
    if disk_node is None or disk_target is None:'''
if text.count(loop_anchor) != 1:
    raise SystemExit('Disk wait loop changed')
text = text.replace(loop_anchor, replacement)

compile(text, str(path), 'exec')
path.write_text(text, encoding='utf-8')
print('Disk rescan fallback enabled for this disposable run.')
