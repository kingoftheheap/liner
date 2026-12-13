#!/usr/bin/env bash
# Generate tiny (0.2s silence) tagged audio fixtures, one per format family, for
# the TagKit round-trip tests. Reproducible: re-run to regenerate. Requires ffmpeg.
# The outputs are committed so the test suite needs no encoders to run.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Fixtures"
mkdir -p "$OUT"
command -v ffmpeg >/dev/null 2>&1 || { echo "error: ffmpeg required (brew install ffmpeg)" >&2; exit 1; }

TITLE="Liner Sample"
ARTIST="Test Artist"
ALBUM="Test Album"
SRC=(-f lavfi -i anullsrc=r=44100:cl=stereo -t 0.2)
META=(-metadata title="$TITLE" -metadata artist="$ARTIST" -metadata album="$ALBUM")

gen() {
    local ext="$1"; shift
    ffmpeg -loglevel error -y "${SRC[@]}" "${META[@]}" "$@" "$OUT/sample.$ext"
    echo "  sample.$ext"
}

echo "Generating fixtures in $OUT:"
gen mp3  -c:a libmp3lame -b:a 64k   # ID3v2 (TAG-02)
gen flac -c:a flac                  # Vorbis Comments (TAG-04)
gen ogg  -c:a vorbis -strict -2     # Vorbis Comments (TAG-04) — native experimental encoder
gen opus -c:a libopus              # Vorbis Comments (TAG-04)
gen m4a  -c:a aac                   # iTunes MP4 atoms (TAG-03)
gen wav  -c:a pcm_s16le             # ID3 in RIFF
gen aiff -c:a pcm_s16be             # ID3 in AIFF
gen wv   -c:a wavpack               # APE tags (TAG-05)
# Untagged copies (FMT-04, #98): no metadata and no encoder tag. Ogg and Opus must carry a
# comment block, so theirs holds only ENCODER.
UNTAGGED=(-map_metadata -1 -fflags +bitexact -flags:a +bitexact)
untagged() {
    local ext="$1"; shift
    ffmpeg -loglevel error -y "${SRC[@]}" "${UNTAGGED[@]}" "$@" "$OUT/untagged.$ext"
    echo "  untagged.$ext"
}
untagged mp3  -c:a libmp3lame -b:a 64k -id3v2_version 0
untagged flac -c:a flac
untagged ogg  -c:a vorbis -strict -2
untagged opus -c:a libopus
untagged m4a  -c:a aac
untagged wav  -c:a pcm_s16le
untagged aiff -c:a pcm_s16be
untagged wv   -c:a wavpack
echo "done."
