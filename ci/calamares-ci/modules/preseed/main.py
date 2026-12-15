"""Fill in what the installer's pages would have asked, for the CI install test.

The values are deliberately obvious and disposable: this never runs on a real
machine, only in the test image built with MOALGEBRY_CI_INSTALL=1.
"""
import libcalamares


def pretty_name():
    return "Preseed"


def run():
    gs = libcalamares.globalstorage
    # The test disk is the only virtio disk the harness attaches.
    gs.insert("selectedDisk", "/dev/vda")
    gs.insert("selectedDiskRootMount", "/")
    gs.insert("fullname", "Moalgebry Test")
    gs.insert("username", "moalgebry")
    gs.insert("hostname", "moalgebry-test")
    gs.insert("password", "moalgebry")
    gs.insert("autologinUser", "moalgebry")
    return None
