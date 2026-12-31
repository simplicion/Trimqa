"""Word timestamps for narration aligned deterministically to written script via offline faster-whisper.
usage: align-words <narration.wav> <script.txt> <words.json> [--model base] [--language auto]
"""
import argparse
import difflib
import json
import os
import re
import subprocess
import numpy as np
import imageio_ffmpeg
from faster_whisper import WhisperModel

ap = argparse.ArgumentParser()
ap.add_argument("wav")
ap.add_argument("script_path")
ap.add_argument("out")
ap.add_argument("--model", default=os.environ.get("WHISPER_MODEL", "auto"))
ap.add_argument("--language", default="auto")
args = ap.parse_args()

raw = subprocess.run(
    [imageio_ffmpeg.get_ffmpeg_exe(), "-v", "error", "-i", args.wav, "-ac", "1", "-ar", "16000", "-f", "s16le", "-"],
    capture_output=True,
    check=True,
).stdout
audio = np.frombuffer(raw, np.int16).astype(np.float32) / 32768.0
models_dir = os.environ.get("WHISPER_MODELS_DIR", "/opt/whisper-models")
model_name = args.model
if model_name == "auto":
    model_name = "small" if os.path.isdir(os.path.join(models_dir, "models--Systran--faster-whisper-small")) else "base"
model_kwargs = {"device": "cpu", "compute_type": "int8"}
if os.path.isdir(models_dir):
    model_kwargs["download_root"] = models_dir

lang_arg = None if args.language == "auto" else args.language
segs, _ = WhisperModel(model_name, **model_kwargs).transcribe(
    audio, word_timestamps=True, vad_filter=False, language=lang_arg
)
heard = [w for s in segs for w in (s.words or [])]

norm = lambda s: re.sub(r"[^\w']", "", s.lower().replace("’", "'"), flags=re.UNICODE)
script = [w for w in open(args.script_path, encoding="utf-8").read().split() if norm(w)]
a, b = [norm(w) for w in script], [norm(w.word) for w in heard]
times = [None] * len(script)

for tag, i0, i1, j0, j1 in difflib.SequenceMatcher(None, a, b, autojunk=False).get_opcodes():
    if tag == "equal":
        for k in range(i1 - i0):
            times[i0 + k] = (heard[j0 + k].start, heard[j0 + k].end)
    elif tag == "replace" and i1 - i0 == j1 - j0:
        for k in range(i1 - i0):
            times[i0 + k] = (heard[j0 + k].start, heard[j0 + k].end)

missing = [i for i, t in enumerate(times) if t is None]
for i in missing:
    p = next((k for k in range(i - 1, -1, -1) if times[k]), None)
    n_idx = next((k for k in range(i + 1, len(times)) if times[k] and k not in missing), None)
    t0 = times[p][1] if p is not None else 0.0
    t1 = times[n_idx][0] if n_idx is not None else len(audio) / 16000
    run = [k for k in missing if (p is None or k > p) and (n_idx is None or k < n_idx)]
    j = run.index(i)
    step = (t1 - t0) / max(1, len(run))
    times[i] = (t0 + j * step, t0 + (j + 1) * step)

win = 320
n = len(audio) // win
rms = np.sqrt((audio[: n * win].reshape(n, win) ** 2).mean(axis=1) + 1e-12) if n > 0 else np.array([1e-6])
loud = np.nonzero(20 * np.log10(rms) > -40)[0]
speech_end = float((loud[-1] + 1) * win / 16000) if len(loud) else len(audio) / 16000

out_payload = {
    "speech_end": round(speech_end, 3),
    "words": [{"w": w, "t": round(t[0], 3), "end": round(t[1], 3)} for w, t in zip(script, times)],
}
with open(args.out, "w", encoding="utf-8") as fh:
    json.dump(out_payload, fh, indent=1, ensure_ascii=False)
print(
    f"[align-words] {len(script)} words, {len(heard)} heard, {len(missing)} interpolated; speech ends at {speech_end:.2f}s"
)
