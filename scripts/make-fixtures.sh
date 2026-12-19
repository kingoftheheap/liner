#!/usr/bin/env bash
# Generate tiny (0.2s silence) tagged audio fixtures, one per format family, for
# the TagKit round-trip tests. Reproducible: re-run to regenerate. Requires ffmpeg,
# python3 (DSF) and mpcenc (MPC: brew install musepack).
# The outputs are committed so the test suite needs no encoders to run.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
OUT="$ROOT/Fixtures"
mkdir -p "$OUT"
command -v ffmpeg >/dev/null 2>&1 || { echo "error: ffmpeg required (brew install ffmpeg)" >&2; exit 1; }
command -v mpcenc >/dev/null 2>&1 || { echo "error: mpcenc required (brew install musepack)" >&2; exit 1; }
command -v python3 >/dev/null 2>&1 || { echo "error: python3 required" >&2; exit 1; }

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
gen aiff -c:a pcm_s16be             # ffmpeg writes only the title, as an AIFF NAME chunk (not ID3); TagKitC reads it (#18)
gen wv   -c:a wavpack               # APE tags (TAG-05)
gen mp4  -c:a aac -f mp4            # iTunes MP4 atoms (TAG-03)
gen m4b  -c:a aac -f mp4            # audiobook MP4
gen m4v  -c:a aac -f mp4            # ffmpeg's own .m4v muxer is raw video, so force mp4
gen mka  -c:a flac                  # Matroska tags (TagLib 2.2+)
gen mkv  -c:a flac -f matroska
gen webm -c:a libopus               # Matroska tags in WebM
python3 -I "$ROOT/scripts/make-dsf-fixture.py" "$OUT/sample.dsf" "$TITLE" "$ARTIST" "$ALBUM"
echo "  sample.dsf"                 # ID3v2 at the end of the file
# mpcenc writes APEv2 tags (TAG-05) and reads only WAV, so encode silence to a WAV first.
MPC_TMP="$(mktemp -d)"
MPC_WAV="$MPC_TMP/silence.wav"
ffmpeg -loglevel error -y -f lavfi -i anullsrc=r=44100:cl=stereo -t 0.2 -c:a pcm_s16le "$MPC_WAV"
mpcenc --silent --overwrite --artist "$ARTIST" --album "$ALBUM" --tag "Title=$TITLE" "$MPC_WAV" "$OUT/sample.mpc"
echo "  sample.mpc"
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
untagged mp4  -c:a aac -f mp4
untagged m4b  -c:a aac -f mp4
untagged m4v  -c:a aac -f mp4
untagged mka  -c:a flac
untagged mkv  -c:a flac -f matroska
untagged webm -c:a libopus
python3 -I "$ROOT/scripts/make-dsf-fixture.py" "$OUT/untagged.dsf"
echo "  untagged.dsf"
mpcenc --silent --overwrite "$MPC_WAV" "$OUT/untagged.mpc"
echo "  untagged.mpc"
rm -rf "$MPC_TMP"
python3 -I "$ROOT/scripts/make-split-fixtures.py" "$OUT/split"
echo "  split/ (Split by chapters, #61)"
echo "done."
