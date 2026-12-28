#!/usr/bin/env python3
"""Add translations to a compiled gettext catalogue, keeping every entry it has.

    merge-mo.py BASE.mo ADDITIONS.po OUTPUT.mo

The catalogue GNOME Software ships for Arabic is missing a few strings, and a file
with only those strings in it would delete the rest of the translation. This reads
the catalogue that ships, adds what the additions file carries, and writes the whole
thing back. The additions file is an ordinary .po fragment: msgid/msgstr pairs, no
header needed. An msgid the catalogue already has is replaced, not duplicated.
"""

import struct
import sys


def read_mo(path):
    """Every (msgid, msgstr) in a .mo file, header entry included."""
    with open(path, "rb") as handle:
        data = handle.read()
    magic, _revision, count, original_offset, translation_offset = struct.unpack_from(
        "<5I", data, 0
    )
    if magic not in (0x950412DE, 0xDE120495):
        raise SystemExit(f"{path}: not a gettext catalogue")
    entries = {}
    for index in range(count):
        length, offset = struct.unpack_from("<2I", data, original_offset + index * 8)
        msgid = data[offset : offset + length]
        length, offset = struct.unpack_from("<2I", data, translation_offset + index * 8)
        msgstr = data[offset : offset + length]
        entries[msgid] = msgstr
    return entries


def read_po(path):
    """msgid/msgstr pairs from a .po fragment, header and comments ignored."""
    pairs = {}
    msgid = None
    msgstr = None
    with open(path, encoding="utf-8") as handle:
        for line in handle:
            line = line.rstrip("\n")
            if line.startswith("msgid "):
                if msgid is not None and msgstr is not None and msgid:
                    pairs[msgid] = msgstr
                msgid = _unquote(line[6:])
                msgstr = None
            elif line.startswith("msgstr "):
                msgstr = _unquote(line[7:])
    if msgid is not None and msgstr is not None and msgid:
        pairs[msgid] = msgstr
    return pairs


def _unquote(value):
    value = value.strip()
    if len(value) >= 2 and value[0] == '"' and value[-1] == '"':
        value = value[1:-1]
    # Only the escapes a .po file uses, and never through unicode_escape: that decodes
    # the bytes as latin-1 and turns Arabic into mojibake.
    out = []
    escaped = False
    for character in value:
        if escaped:
            out.append({"n": "\n", "t": "\t", '"': '"', "\\": "\\"}.get(character, character))
            escaped = False
        elif character == "\\":
            escaped = True
        else:
            out.append(character)
    return "".join(out)


def write_mo(entries, path):
    """A .mo file, sorted by msgid, with no hash table (gettext searches without one)."""
    keys = sorted(entries)
    count = len(keys)
    originals = [key if isinstance(key, bytes) else key.encode() for key in keys]
    translations = [entries[key] if isinstance(entries[key], bytes) else entries[key].encode() for key in keys]
    header = struct.pack("<7I", 0x950412DE, 0, count, 28, 28 + count * 8, 0, 0)
    original_table_size = count * 8
    translation_table_size = count * 8
    strings_offset = 28 + original_table_size + translation_table_size
    original_table = b""
    translation_table = b""
    blob = b""
    for item in originals:
        original_table += struct.pack("<2I", len(item), strings_offset + len(blob))
        blob += item + b"\x00"
    for item in translations:
        translation_table += struct.pack("<2I", len(item), strings_offset + len(blob))
        blob += item + b"\x00"
    with open(path, "wb") as handle:
        handle.write(header + original_table + translation_table + blob)


def main():
    if len(sys.argv) != 4:
        raise SystemExit(__doc__)
    base, additions, output = sys.argv[1:4]
    entries = read_mo(base)
    added = read_po(additions)
    if b"" not in entries:
        raise SystemExit(f"{base}: no header entry, refusing to write a catalogue without one")
    before = len(entries)
    for msgid, msgstr in added.items():
        if not msgstr:
            continue
        entries[msgid.encode()] = msgstr.encode()
    write_mo(entries, output)
    print(f"{output}: {before} entries, {len(added)} added or replaced from {additions}")


if __name__ == "__main__":
    main()
