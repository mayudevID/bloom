#!/usr/bin/env python3
"""Generate Bloom's original 25-second Pomodoro chime using only stdlib."""

import math
import struct
import wave
from pathlib import Path


RATE = 44_100
DURATION_SECONDS = 25
NOTES = ((0.00, 880.0), (0.58, 1174.66), (1.16, 1396.91), (1.74, 1174.66), (2.32, 880.0))


def generate(destination: Path) -> None:
    destination.parent.mkdir(parents=True, exist_ok=True)
    with wave.open(str(destination), "wb") as output:
        output.setnchannels(1)
        output.setsampwidth(2)
        output.setframerate(RATE)
        samples = []
        for index in range(RATE * DURATION_SECONDS):
            phase = (index / RATE) % 3.0
            value = 0.0
            for start, frequency in NOTES:
                local = phase - start
                if 0 <= local < 0.42:
                    envelope = min(local / 0.012, 1.0) * max(0.0, 1 - local / 0.42)
                    value += 0.22 * envelope * (
                        math.sin(2 * math.pi * frequency * local)
                        + 0.18 * math.sin(2 * math.pi * frequency * 2 * local)
                    )
            samples.append(struct.pack("<h", int(max(-0.8, min(0.8, value)) * 32767)))
        output.writeframes(b"".join(samples))


if __name__ == "__main__":
    source = Path("assets/audio/pomodoro_session_complete.wav")
    generate(source)
    for target in (
        Path("android/app/src/main/res/raw/pomodoro_session_complete.wav"),
        Path("ios/Runner/pomodoro_session_complete.wav"),
    ):
        target.parent.mkdir(parents=True, exist_ok=True)
        target.write_bytes(source.read_bytes())
