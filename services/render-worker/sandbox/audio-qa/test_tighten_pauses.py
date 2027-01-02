"""End-to-end simulation test for tighten-pauses.py audio + word timestamp + speech_end sync."""
import json
import math
import subprocess
import sys
import tempfile
import wave
from pathlib import Path

import numpy as np


def _write_test_wav(path: Path, sr: int, duration_s: float, bursts: list[tuple[float, float]]) -> None:
    n = int(round(duration_s * sr))
    audio = np.zeros(n, dtype=np.float32)
    t = np.arange(n, dtype=np.float32) / sr
    for st, en in bursts:
        i0, i1 = int(st * sr), int(en * sr)
        audio[i0:i1] = 0.45 * np.sin(2 * math.pi * 440.0 * t[i0:i1])
    pcm = (np.clip(audio, -1.0, 1.0) * 32767).astype(np.int16).tobytes()
    with wave.open(str(path), "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(sr)
        w.writeframes(pcm)


def _read_wav(path: Path) -> tuple[int, np.ndarray]:
    with wave.open(str(path), "rb") as w:
        sr = w.getframerate()
        raw = w.readframes(w.getnframes())
    return sr, np.frombuffer(raw, np.int16).astype(np.float32) / 32768.0


def test_tighten_pauses_keeps_words_and_speech_end_synced():
    sr = 48000
    bursts = [(0.20, 0.65), (2.10, 2.55), (4.20, 4.70)]
    script = Path(__file__).resolve().parent / "tighten-pauses.py"

    with tempfile.TemporaryDirectory() as td:
        tdir = Path(td)
        in_wav = tdir / "raw.wav"
        out_wav = tdir / "tight.wav"
        words_in = tdir / "words.json"
        words_out = tdir / "words_tight.json"

        _write_test_wav(in_wav, sr, 5.20, bursts)
        words_in.write_text(
            json.dumps(
                {
                    "speech_end": 4.70,
                    "words": [
                        {"w": "one", "t": 0.20, "end": 0.65},
                        {"w": "two", "t": 2.10, "end": 2.55},
                        {"w": "three", "t": 4.20, "end": 4.70},
                    ],
                }
            ),
            encoding="utf-8",
        )

        proc = subprocess.run(
            [sys.executable, str(script), str(in_wav), str(words_in), str(out_wav), "--target", "0.36", "--out-words", str(words_out)],
            capture_output=True,
            text=True,
            check=True,
        )
        assert "synced 3 words" in proc.stdout

        out_sr, out_audio = _read_wav(out_wav)
        assert out_sr == sr
        # Long 1.45s and 1.65s gaps must shrink significantly
        assert len(out_audio) / out_sr < 3.60

        synced = json.loads(words_out.read_text(encoding="utf-8"))
        assert len(synced["words"]) == 3

        # Verify each shifted [t, end] window aligns directly over high-RMS tone burst in out_audio
        for item in synced["words"]:
            i0 = int(item["t"] * out_sr)
            i1 = int(item["end"] * out_sr)
            seg = out_audio[i0:i1]
            rms = float(np.sqrt(np.mean(seg ** 2)))
            assert rms > 0.20, f"Word {item['w']} shifted to [{item['t']}, {item['end']}] missed audio burst (rms={rms})"

        # Verify speech_end matches actual last loud sample in out_audio within 0.05s
        loud_idx = np.nonzero(np.abs(out_audio) > 0.05)[0]
        actual_last_sound = float(loud_idx[-1]) / out_sr
        assert abs(synced["speech_end"] - actual_last_sound) <= 0.05
