#!/usr/bin/env python3
"""Regenerate edid-nondesktop.bin from edid.bin (the in-case panel's own EDID).

The CTA extension is replaced by one holding only a Microsoft VSDB (specialized display,
desktop_usage=0), which makes Linux mark the connector non-desktop: compositors ignore it
as a monitor and offer it for DRM leasing.
"""
import pathlib

here = pathlib.Path(__file__).parent
edid = (here / "edid.bin").read_bytes()
assert len(edid) == 256 and edid[126] == 1 and edid[128] == 2
# data block: tag 3 (vendor), length 21; OUI 0xCA125C; version 3; flags 0
vsdb = bytes([0x75, 0x5C, 0x12, 0xCA, 0x03, 0x00]) + bytes(16)
ext = bytes([0x02, 0x03, 4 + len(vsdb), 0x00]) + vsdb
ext += bytes(127 - len(ext))
ext += bytes([-sum(ext) % 256])
(here / "edid-nondesktop.bin").write_bytes(edid[:128] + ext)
