# Future updates

Things that were decided, or asked for, but are not in the image yet. Each entry
records what it is, where it comes from, and what has to be true before it goes in,
so it can be picked up later without guessing.

## rustyfiles as the file manager

Requested by Mohamed on 2026-12-21 as a **future update**. It is not in the image,
and the default file manager has not been changed.

| | |
| --- | --- |
| What | rustyfiles, a file manager written in Rust |
| Site | https://rustyfiles.com |
| Source | https://github.com/gelenmedya/rustyfiles |
| Licence | MIT |
| Stars | 17,439 |
| Project age | created 2026-11-07, so about six weeks old at the time of the request |
| Latest release | `v1.3.2`, published 2026-12-20 |
| Linux package | `rustyfiles-linux-x86_64.deb`, 44,378,144 bytes (about 44 MB) |
| Checksums | `rustyfiles-linux-SHA256SUMS`, published with the same release |
| Also published | `x86_64` AppImage and rpm, and `aarch64` AppImage, deb and rpm |

Linux support is still described as experimental and is moving quickly: the deb,
rpm and AppImage only appeared from 1.3.2. That is why it waits.

### How it goes in when it does

1. Download `rustyfiles-linux-x86_64.deb` and `rustyfiles-linux-SHA256SUMS` from the
   release page, and check the deb against the checksum file before anything else.
2. Install that deb. **Not** the AppImage: an AppImage is a self-contained binary
   with no package manager record, no signature path through apt, and no clean
   upgrade or removal.
3. Ship it as its own package in our repository rather than a loose deb in the
   image, so updates arrive with everything else.
4. Only then decide whether it becomes the default file manager, and if it does,
   keep the current one installed until the replacement has been photographed
   working on an installed system, in both languages.
