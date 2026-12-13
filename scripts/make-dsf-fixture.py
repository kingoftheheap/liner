#!/usr/bin/env python3
"""Write a tiny DSF (DSD stream file) fixture: one 4096-byte block of DSD silence
per stereo channel, optionally followed by an ID3v2.4 tag. No common encoder writes
DSF, so make-fixtures.sh calls this instead of ffmpeg.

Usage: make-dsf-fixture.py OUT.dsf [TITLE ARTIST ALBUM]
"""
import struct
import sys

CHANNELS = 2
BLOCK = 4096  # bytes per channel block, fixed by the DSF spec
SILENCE = 0x69  # DSD idle pattern


def syncsafe(n: int) -> bytes:
    return bytes([(n >> 21) & 0x7F, (n >> 14) & 0x7F, (n >> 7) & 0x7F, n & 0x7F])


def id3v24(fields: dict) -> bytes:
    frames = b""
    for frame_id, text in fields.items():
        body = b"\x03" + text.encode("utf-8")  # 3 = UTF-8
        frames += frame_id.encode("ascii") + syncsafe(len(body)) + b"\x00\x00" + body
    return b"ID3\x04\x00\x00" + syncsafe(len(frames)) + frames


def main() -> None:
    out = sys.argv[1]
    tag = b""
    if len(sys.argv) == 5:
        title, artist, album = sys.argv[2:5]
        tag = id3v24({"TIT2": title, "TPE1": artist, "TALB": album})

    data = bytes([SILENCE]) * (BLOCK * CHANNELS)
    data_chunk = b"data" + struct.pack("<Q", 12 + len(data)) + data
    fmt_chunk = b"fmt " + struct.pack(
        "<QIIIIIIQII",
        52,  # chunk size
        1,  # format version
        0,  # format id: DSD raw
        2,  # channel type: stereo
        CHANNELS,
        2_822_400,  # sampling frequency (DSD64)
        1,  # bits per sample
        BLOCK * 8,  # sample count per channel
        BLOCK,  # block size per channel
        0,  # reserved
    )
    head_size = 28
    total = head_size + len(fmt_chunk) + len(data_chunk) + len(tag)
    metadata_offset = head_size + len(fmt_chunk) + len(data_chunk) if tag else 0
    dsd_chunk = b"DSD " + struct.pack("<QQQ", head_size, total, metadata_offset)

    with open(out, "wb") as f:
        f.write(dsd_chunk + fmt_chunk + data_chunk + tag)


if __name__ == "__main__":
    main()
