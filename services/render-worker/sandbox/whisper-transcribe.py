#!/opt/whisper-venv/bin/python3
"""Offline word-level speech transcription CLI powered by faster-whisper (CTranslate2 INT8)."""
import argparse
import hashlib
import json
import os
import shutil
import subprocess
import tempfile
from pathlib import Path
from faster_whisper import WhisperModel


def format_srt_ts(sec: float) -> str:
    ms_total = max(0, int(round(sec * 1000)))
    hrs = ms_total // 3_600_000
    mins = (ms_total % 3_600_000) // 60_000
    secs = (ms_total % 60_000) // 1000
    ms = ms_total % 1000
    return f"{hrs:02d}:{mins:02d}:{secs:02d},{ms:03d}"


def write_srt(segments: list, srt_path: str) -> None:
    lines = []
    for idx, seg in enumerate(segments, 1):
        lines.append(str(idx))
        lines.append(f"{format_srt_ts(seg['start'])} --> {format_srt_ts(seg['end'])}")
        lines.append(seg["text"].strip())
        lines.append("")
    Path(srt_path).parent.mkdir(parents=True, exist_ok=True)
    Path(srt_path).write_text("\n".join(lines), encoding="utf-8")


def main() -> None:
    ap = argparse.ArgumentParser(description="Transcribe audio/video with word timestamps via faster-whisper")
    ap.add_argument("--audio", required=True, help="Input audio or video file path")
    ap.add_argument("--out", required=True, help="Output JSON file path")
    ap.add_argument("--srt", default="", help="Optional output SRT subtitle file")
    ap.add_argument("--language", default="", help="Optional ISO language code (e.g. en, hi)")
    ap.add_argument("--model", default="base", help="Whisper model size (default: base)")
    args = ap.parse_args()

    src = Path(args.audio)
    if not src.exists():
        raise FileNotFoundError(f"Audio/video input not found: {src}")

    h = hashlib.sha256()
    with open(src, "rb") as rf:
        while chunk := rf.read(1024 * 1024):
            h.update(chunk)
    cache_dir = Path("/tmp/whisper-cache")
    cache_dir.mkdir(parents=True, exist_ok=True)
    lang_tag = args.language.strip() or "auto"
    cache_file = cache_dir / f"{h.hexdigest()[:24]}_{args.model}_{lang_tag}.json"
    if cache_file.exists() and cache_file.stat().st_size > 32:
        try:
            cached = json.loads(cache_file.read_text(encoding="utf-8"))
            out_path = Path(args.out)
            out_path.parent.mkdir(parents=True, exist_ok=True)
            shutil.copyfile(cache_file, out_path)
            if args.srt and isinstance(cached.get("segments"), list):
                write_srt(cached["segments"], args.srt)
            print(f"[whisper-transcribe] cache-hit words={len(cached.get('words', []))} lang={cached.get('language')} duration={cached.get('durationSec')}s -> {out_path}")
            return
        except Exception:
            pass

    with tempfile.NamedTemporaryFile(suffix=".wav", delete=False) as tf:
        wav_path = tf.name

    try:
        subprocess.run(
            ["ffmpeg", "-y", "-i", str(src), "-vn", "-ac", "1", "-ar", "16000", "-f", "wav", wav_path],
            check=True,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        )

        model = WhisperModel(
            args.model,
            device="cpu",
            compute_type="int8",
            download_root=os.environ.get("WHISPER_MODELS_DIR", "/opt/whisper-models"),
            local_files_only=True,
        )
        kw = {"word_timestamps": True, "vad_filter": True}
        if args.language.strip():
            kw["language"] = args.language.strip()

        raw_segments, info = model.transcribe(wav_path, **kw)
        segments_out = []
        words_out = []
        full_text_parts = []

        for seg in raw_segments:
            seg_words = []
            for w in (seg.words or []):
                w_item = {
                    "word": w.word.strip(),
                    "start": round(float(w.start), 3),
                    "end": round(float(w.end), 3),
                    "probability": round(float(getattr(w, "probability", 1.0)), 3),
                }
                if w_item["word"]:
                    seg_words.append(w_item)
                    words_out.append(w_item)
            txt = (seg.text or "").strip()
            if txt:
                full_text_parts.append(txt)
            segments_out.append({
                "start": round(float(seg.start), 3),
                "end": round(float(seg.end), 3),
                "text": txt,
                "words": seg_words,
            })

        payload = {
            "language": getattr(info, "language", "en"),
            "durationSec": round(float(getattr(info, "duration", 0.0)), 3),
            "text": " ".join(full_text_parts).strip(),
            "words": words_out,
            "segments": segments_out,
        }
        out_path = Path(args.out)
        out_path.parent.mkdir(parents=True, exist_ok=True)
        serialized = json.dumps(payload, indent=2, ensure_ascii=False)
        out_path.write_text(serialized, encoding="utf-8")
        try:
            cache_file.write_text(serialized, encoding="utf-8")
        except OSError:
            pass

        if args.srt:
            write_srt(segments_out, args.srt)

        print(f"[whisper-transcribe] words={len(words_out)} lang={payload['language']} duration={payload['durationSec']}s -> {out_path}")
    finally:
        try:
            os.remove(wav_path)
        except OSError:
            pass


if __name__ == "__main__":
    main()
