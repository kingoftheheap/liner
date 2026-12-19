"""Audio for the Split by chapters tests (#61): a 30 s "book" of noise, cut into 4 files whose
ends ignore the chapters. Noise bursts stand in for speech, so every moment is different.

Chapters (s): 3, 14 (covers 3 files), 5 (inside one file), 8 (covers 2 files). Each chapter
ends with a 1.2 s pause. Usage: make-split-fixtures.py <output folder>. Needs ffmpeg.
"""

import array
import random
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

RATE = 44100
CHAPTERS = [3, 14, 5, 8]
FILE_ENDS = [0, 10, 15, 24, 30]
KINDS = {
    "mono.mp3": ["-ac", "1", "-ar", "24000", "-c:a", "libmp3lame", "-b:a", "32k"],
    "stereo-vbr.mp3": ["-c:a", "libmp3lame", "-q:a", "9"],
    "stereo.m4b": ["-c:a", "aac", "-b:a", "48k", "-f", "mp4"],
}


def book() -> array.array:
    rng = random.Random(61)
    samples = array.array("h")
    low = 0.0
    for length in CHAPTERS:
        talk = length - 1.2
        for frame in range(length * RATE):
            time = frame / RATE
            speaking = time < talk and time % 0.5 < 0.38
            low += 0.25 * (rng.uniform(-1, 1) - low)  # keeps most energy below a few kHz
            level = 16000 if speaking else 12
            samples.append(int(low * level))
            samples.append(int(low * level * 0.6))
    return samples


def main() -> None:
    out = Path(sys.argv[1])
    samples = book()
    with tempfile.TemporaryDirectory() as folder:
        for number, (start, end) in enumerate(zip(FILE_ENDS, FILE_ENDS[1:]), 1):
            wav = Path(folder) / f"{number}.wav"
            with wave.open(str(wav), "wb") as file:
                file.setnchannels(2)
                file.setsampwidth(2)
                file.setframerate(RATE)
                file.writeframes(samples[start * RATE * 2 : end * RATE * 2].tobytes())
            for kind, options in KINDS.items():
                stem, ext = kind.rsplit(".", 1)
                target = out / stem
                target.mkdir(parents=True, exist_ok=True)
                subprocess.run(
                    ["ffmpeg", "-loglevel", "error", "-y", "-i", str(wav), "-map_metadata", "-1",
                     *options, str(target / f"Part {number}.{ext}")],
                    check=True,
                )


if __name__ == "__main__":
    main()
