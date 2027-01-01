#!/usr/bin/env bash
set -euo pipefail

VOICE="auto"
STYLE=""
LANG_HINT="${TRIMQA_SPOKEN_LANG:-}"
TEXT=""
TEXT_FILE=""
OUT="/workspace/out/voice.wav"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --voice) VOICE="$2"; shift 2 ;;
    --style) STYLE="$2"; shift 2 ;;
    --lang) LANG_HINT="$2"; shift 2 ;;
    --text) TEXT="$2"; shift 2 ;;
    --text-file) TEXT_FILE="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

mkdir -p "$(dirname "${OUT}")"

INPUT_TEXT=""
if [[ -n "${TEXT_FILE}" ]]; then
  INPUT_TEXT="$(cat "${TEXT_FILE}")"
elif [[ -n "${TEXT}" ]]; then
  INPUT_TEXT="${TEXT}"
else
  INPUT_TEXT="$(cat)"
fi

REQUESTED_VOICE="${VOICE}"
REQUESTED_STYLE="${STYLE}"
REQUESTED_LANG="${LANG_HINT}"
OUT_WAV="${OUT}"
export REQUESTED_VOICE REQUESTED_STYLE REQUESTED_LANG INPUT_TEXT OUT_WAV

/opt/whisper-venv/bin/python3 - <<'PY'
import base64
import http.client
import json
import os
import re
import shutil
import socket
import subprocess
import sys
import tempfile
import urllib.request

req_voice = (os.environ.get("REQUESTED_VOICE") or "auto").strip().lower()
req_style = (os.environ.get("REQUESTED_STYLE") or "").strip()
req_lang = (os.environ.get("REQUESTED_LANG") or "").strip().lower()
raw_text = (os.environ.get("INPUT_TEXT") or "").strip()
out_wav = os.environ["OUT_WAV"]

if not raw_text:
    sys.exit(2)

# Clean currency/percent symbols slightly for natural TTS reading
def normalize_tts_text(t: str) -> str:
    t = re.sub(r"₹\s*([0-9][0-9,]*(?:\.\d+)?)", r"\1 rupees", t)
    t = re.sub(r"(\d+)\s*%", r"\1 percent", t)
    return re.sub(r"\s+", " ", t).strip()

text = normalize_tts_text(raw_text)

HINGLISH_MARKERS = {
    "aaj", "hum", "aap", "kya", "hai", "hain", "nahi", "kaise", "aur", "bhi",
    "karo", "dekho", "samjho", "wala", "wali", "wale", "matlab", "kyunki",
    "kyonki", "agar", "toh", "liye", "baat", "bhai", "yaar", "dost", "paise",
    "paisa", "samajh", "sikho", "batao", "chalo", "sab", "mein", "abhi",
    "yaha", "waha", "yahan", "wahan", "kuch", "bahut", "bohot", "sirf", "jaise",
    "kyu", "kyon", "hota", "hoti", "hote", "karna", "karein", "milta", "sakta",
    "sakte", "chahiye", "apna", "apne", "apni", "mera", "tera", "hamara", "tumhara",
    "unka", "iska", "sabse", "pehle", "baad", "din", "raat", "kaam", "accha",
    "achha", "bilkul", "zaroor", "ekdum", "lekin", "phir", "fir", "yeh", "ye",
    "woh", "wo", "iska", "uska", "namaste", "dosto",
    "ne", "se", "ko", "ki", "ka", "ke", "ab", "tab", "di", "diya", "diye",
    "kiya", "kiye", "karke", "banaye", "bana", "saari", "naye", "naya", "nayi",
    "jaldi", "daal", "dalo", "isme", "usme", "baaki", "paanch", "ghante",
    "rahega", "khatam", "jhanjhat", "suno", "mast", "rahi", "raha", "rahe",
    "hoon", "hun", "aapke", "apke", "uda", "neend", "pehla", "dusra", "teesra",
    "samjhao", "bata", "dekha", "chale", "jayenge", "jayega", "karne", "pure",
    "chaliye", "samajhte", "waqt", "zyada", "asli", "andaza", "zaroori", "magar",
}

REGIONAL_RANGES = [
    ("urdu", r"[\u0600-\u06FF]", "ur-PK-AsadNeural", "ur-PK-UzmaNeural"),
    ("tamil", r"[\u0B80-\u0BFF]", "ta-IN-ValluvarNeural", "ta-IN-PallaviNeural"),
    ("telugu", r"[\u0C00-\u0C7F]", "te-IN-MohanNeural", "te-IN-ShrutiNeural"),
    ("bengali", r"[\u0980-\u09FF]", "bn-IN-BashkarNeural", "bn-IN-TanishaaNeural"),
    ("gujarati", r"[\u0A80-\u0AFF]", "gu-IN-NiranjanNeural", "gu-IN-DhwaniNeural"),
    ("kannada", r"[\u0C80-\u0CFF]", "kn-IN-GaganNeural", "kn-IN-SapnaNeural"),
    ("malayalam", r"[\u0D00-\u0D7F]", "ml-IN-MidhunNeural", "ml-IN-SobhanaNeural"),
    ("punjabi", r"[\u0A00-\u0A7F]", "pa-IN-OjasNeural", "pa-IN-VaaniNeural"),
]

def detect_language(sample: str):
    for lang, pattern, m_edge, f_edge in REGIONAL_RANGES:
        if re.search(pattern, sample):
            return ("regional_indic", (lang, m_edge, f_edge))
    if re.search(r"[\u0900-\u0963\u0966-\u097F]", sample):
        return ("devanagari", None)
    words = re.findall(r"[a-zA-Z]+", sample.lower())
    hits = sum(1 for w in words if w in HINGLISH_MARKERS)
    if hits >= 2 or (hits >= 1 and re.search(r"(?:rupees|lakh|crore|₹|namaste)", sample, re.I)):
        return ("hinglish", None)
    if re.search(r"\b(?:rupees|lakh|crore|inr|india|indian)\b|₹", sample, re.I):
        return ("indian_en", None)
    return ("english", None)

lang_kind, regional_info = detect_language(text)
if lang_kind == "english" and req_lang:
    lang_code = req_lang.split(":")[0]
    script_mode = req_lang.split(":")[1] if ":" in req_lang else "native"
    if lang_code.startswith("hi"):
        lang_kind = "hinglish" if script_mode in ("roman_mix", "roman_only") else "devanagari"
    elif lang_code.endswith("-in"):
        lang_kind = "indian_en"

FEMALE_VOICES = {
    "amy", "priyamvada", "edge_in_neerja", "edge_in_swara", "edge_ur_uzma",
    "gemini_in_ananya", "gemini_in_meera", "gemini_kore", "gemini_aoede", "gemini_sulafat",
}
is_female = req_voice in FEMALE_VOICES

GEMINI_SPEAKERS = {
    "gemini_kore": "Kore", "kore": "Kore",
    "gemini_puck": "Puck", "puck": "Puck",
    "gemini_charon": "Charon", "charon": "Charon",
    "gemini_aoede": "Aoede", "aoede": "Aoede",
    "gemini_fenrir": "Fenrir", "fenrir": "Fenrir",
    "gemini_sulafat": "Sulafat", "sulafat": "Sulafat",
    "gemini_in_kabir": "Charon",
    "gemini_in_ananya": "Kore",
    "gemini_in_aarav": "Puck",
    "gemini_in_meera": "Aoede",
}

US_PIPER_VOICES = {"ryan", "amy", "lessac"}
HI_PIPER_VOICES = {"rohan", "hindi", "pratham", "priyamvada"}

gemini_speaker = GEMINI_SPEAKERS.get(req_voice)
effective_style = req_style

# Smart compatibility override & Indian style framing
if req_voice in ("auto", ""):
    if lang_kind in ("hinglish", "devanagari", "regional_indic", "indian_en"):
        gemini_speaker = "Kore" if is_female else "Puck"
    else:
        gemini_speaker = "Kore"
elif lang_kind in ("hinglish", "devanagari", "regional_indic") and req_voice in US_PIPER_VOICES:
    print(f"[tts-generate] Detected {lang_kind} script; overriding incompatible US voice '{req_voice}' -> Indian multilingual TTS", flush=True)
    gemini_speaker = "Kore" if is_female else "Puck"
elif lang_kind in ("hinglish", "regional_indic") and req_voice in HI_PIPER_VOICES:
    print(f"[tts-generate] Detected Romanized Hinglish; upgrading Devanagari-only Piper '{req_voice}' -> Hinglish-capable voice", flush=True)
    gemini_speaker = "Kore" if is_female else "Charon"
elif lang_kind == "english" and req_voice in HI_PIPER_VOICES:
    print(f"[tts-generate] Detected pure English script; overriding Hindi-only '{req_voice}' -> English voice", flush=True)
    gemini_speaker = "Aoede" if is_female else "Charon"
elif req_voice.startswith("edge_") or req_voice == "urdu":
    gemini_speaker = None

if not effective_style:
    if lang_kind == "hinglish":
        effective_style = "Speak in an upbeat, energetic, crisp modern Indian Hinglish creator tone (~155 WPM) with punchy conversational flow, authentic Hindi pronunciation, clear English tech words, and zero sluggish pauses."
    elif lang_kind == "devanagari":
        effective_style = "Speak in an energetic, clear conversational Hindi creator tone (~155 WPM) with authentic Indian pronunciation and tight phrasing."
    elif lang_kind == "regional_indic" and regional_info:
        if regional_info[0] == "urdu":
            effective_style = "Speak in clear conversational Urdu (~155 WPM) with authentic native pronunciation and punchy creator energy."
        else:
            effective_style = f"Speak clearly with upbeat conversational energy (~150 WPM) in {regional_info[0]} with native Indian accent."
    elif lang_kind == "indian_en" or req_voice.startswith("gemini_in_"):
        effective_style = "Speak in a crisp, upbeat modern Indian English creator tone (~155 WPM) with confident energy and tight phrasing."
    else:
        effective_style = "Speak in an upbeat, confident, crisp creator tone (~155 WPM) with engaging energy and zero sluggish pauses."
elif not re.search(r"slow|calm|meditat|soothing|whisper|lullaby|wpm|fast|upbeat|energetic|pace", effective_style, re.I):
    effective_style = f"{effective_style} Deliver with upbeat creator energy (~155 WPM) and crisp articulation."

def try_gemini(speaker: str, style: str, body_text: str) -> bool:
    if not speaker:
        return False
    sock_path = "/workspace/.tts.sock"
    if os.path.exists(sock_path):
        try:
            class UnixHTTPConnection(http.client.HTTPConnection):
                def __init__(self, path):
                    super().__init__("localhost", timeout=60)
                    self.unix_path = path
                def connect(self):
                    s = socket.socket(socket.AF_UNIX, socket.SOCK_STREAM)
                    s.settimeout(60)
                    s.connect(self.unix_path)
                    self.sock = s
            conn = UnixHTTPConnection(sock_path)
            payload = json.dumps({"voice": speaker, "style": style, "text": body_text})
            conn.request("POST", "/tts", body=payload, headers={"Content-Type": "application/json"})
            resp = conn.getresponse()
            raw = resp.read()
            if resp.status == 200 and len(raw) > 44:
                with open(out_wav, "wb") as f:
                    f.write(raw)
                print(f"[tts-generate] Gemini TTS ({speaker}, lang={lang_kind}) -> {out_wav} ({len(raw)} bytes)", flush=True)
                return True
            print(f"[tts-generate] Gemini relay returned {resp.status}: {raw[:160]!r}", file=sys.stderr)
        except Exception as exc:
            print(f"[tts-generate] Gemini relay error: {exc}", file=sys.stderr)

    api_key = os.environ.get("GEMINI_API_KEY", "").strip()
    if api_key:
        try:
            styled_prompt = f"{style}:\n{body_text}" if style else body_text
            gc_payload = {
                "contents": [{"parts": [{"text": styled_prompt}]}],
                "generationConfig": {
                    "responseModalities": ["AUDIO"],
                    "speechConfig": {"voiceConfig": {"prebuiltVoiceConfig": {"voiceName": speaker}}},
                },
            }
            gc_req = urllib.request.Request(
                "https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash-preview-tts:generateContent",
                data=json.dumps(gc_payload).encode("utf-8"),
                headers={"x-goog-api-key": api_key, "Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(gc_req, timeout=30) as r:
                gc_data = json.loads(r.read().decode("utf-8"))
                parts = (gc_data.get("candidates") or [{}])[0].get("content", {}).get("parts", [])
                inline = next((p.get("inlineData") for p in parts if p.get("inlineData", {}).get("data")), None)
                if inline and inline.get("data"):
                    pcm = base64.b64decode(inline["data"])
                    if pcm[:4] == b"RIFF":
                        wav_bytes = pcm
                    else:
                        import struct
                        sr = 24000
                        hdr = struct.pack("<4sI4s4sIHHIIHH4sI", b"RIFF", 36 + len(pcm), b"WAVE", b"fmt ", 16, 1, 1, sr, sr * 2, 2, 16, b"data", len(pcm))
                        wav_bytes = hdr + pcm
                    with open(out_wav, "wb") as f:
                        f.write(wav_bytes)
                    print(f"[tts-generate] Gemini 2.5 TTS BYOK ({speaker}, lang={lang_kind}) -> {out_wav} ({len(wav_bytes)} bytes)", flush=True)
                    return True
        except Exception as exc:
            print(f"[tts-generate] Gemini BYOK error: {exc}", file=sys.stderr)
    return False

def pick_edge_voice() -> str:
    explicit_edge = {
        "edge_in_prabhat": "en-IN-PrabhatNeural",
        "edge_in_neerja": "en-IN-NeerjaExpressiveNeural",
        "edge_in_madhur": "hi-IN-MadhurNeural",
        "edge_in_swara": "hi-IN-SwaraNeural",
        "edge_ur_asad": "ur-PK-AsadNeural",
        "edge_ur_uzma": "ur-PK-UzmaNeural",
        "urdu": "ur-PK-UzmaNeural" if is_female else "ur-PK-AsadNeural",
    }
    if req_voice in explicit_edge:
        return explicit_edge[req_voice]
    if lang_kind == "regional_indic" and regional_info:
        return regional_info[2] if is_female else regional_info[1]
    if lang_kind == "devanagari":
        return "hi-IN-SwaraNeural" if is_female else "hi-IN-MadhurNeural"
    if lang_kind == "hinglish":
        return "en-IN-NeerjaExpressiveNeural" if is_female else "en-IN-PrabhatNeural"
    if lang_kind == "indian_en" or req_voice.startswith("gemini_in_"):
        return "en-IN-NeerjaExpressiveNeural" if is_female else "en-IN-PrabhatNeural"
    return "en-US-AvaNeural" if is_female else "en-US-AndrewNeural"

def try_edge_tts(body_text: str) -> bool:
    edge_bin = "/opt/whisper-venv/bin/edge-tts"
    if not os.path.exists(edge_bin):
        return False
    voice_name = pick_edge_voice()
    want_slow = bool(re.search(r"\b(slow|calm|meditat|soothing|whisper)\b", req_style, re.I))
    rate_arg = "+0%" if want_slow else "+14%"
    tmp_mp3 = out_wav + ".edge.mp3"
    try:
        rc = subprocess.run(
            [edge_bin, "--voice", voice_name, f"--rate={rate_arg}", "--text", body_text, "--write-media", tmp_mp3],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=60,
        )
        if rc.returncode == 0 and os.path.exists(tmp_mp3) and os.path.getsize(tmp_mp3) > 512:
            ff = subprocess.run(
                ["ffmpeg", "-y", "-i", tmp_mp3, "-ar", "24000", "-ac", "1", "-c:a", "pcm_s16le", out_wav],
                stdout=subprocess.PIPE,
                stderr=subprocess.PIPE,
                timeout=60,
            )
            if ff.returncode == 0 and os.path.exists(out_wav) and os.path.getsize(out_wav) > 44:
                print(f"[tts-generate] Edge Neural TTS ({voice_name}, lang={lang_kind}) -> {out_wav}", flush=True)
                return True
    except Exception as exc:
        print(f"[tts-generate] Edge TTS fallback error: {exc}", file=sys.stderr)
    finally:
        if os.path.exists(tmp_mp3):
            try:
                os.remove(tmp_mp3)
            except Exception:
                pass
    return False

def run_piper(body_text: str) -> bool:
    if lang_kind == "devanagari":
        model = "/opt/piper-voices/hi_IN-priyamvada-medium.onnx" if is_female else "/opt/piper-voices/hi_IN-pratham-medium.onnx"
        if not os.path.exists(model):
            model = "/opt/piper-voices/hi_IN-rohan-medium.onnx"
    elif req_voice == "priyamvada":
        model = "/opt/piper-voices/hi_IN-priyamvada-medium.onnx"
    elif req_voice == "pratham":
        model = "/opt/piper-voices/hi_IN-pratham-medium.onnx"
    elif req_voice in ("rohan", "hindi"):
        model = "/opt/piper-voices/hi_IN-rohan-medium.onnx"
    elif req_voice == "amy" or is_female:
        model = "/opt/piper-voices/en_US-amy-medium.onnx"
    elif req_voice == "lessac":
        model = "/opt/piper-voices/en_US-lessac-medium.onnx"
    else:
        model = "/opt/piper-voices/en_US-ryan-medium.onnx"

    if not os.path.exists(model):
        model = "/opt/piper-voices/en_US-ryan-medium.onnx"

    proc = subprocess.run(
        ["/opt/whisper-venv/bin/python3", "-m", "piper", "--model", model, "--output_file", out_wav],
        input=body_text,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        timeout=120,
    )
    if proc.returncode == 0 and os.path.exists(out_wav) and os.path.getsize(out_wav) > 44:
        print(f"[tts-generate] Piper TTS ({os.path.basename(model)}, lang={lang_kind}) -> {out_wav}", flush=True)
        return True
    print(f"[tts-generate] Piper error ({proc.returncode}): {proc.stderr[:250]}", file=sys.stderr)
    return False

def finalize_wav_pacing(wav_path: str, spoken_text: str, style_hint: str) -> None:
    """Trims dead >0.45s silences and enforces crisp minimum creator pacing (>= 135 WPM) unless slow/calm requested."""
    if not os.path.exists(wav_path) or os.path.getsize(wav_path) <= 44:
        return
    if re.search(r"\b(slow|calm|meditat|soothing|whisper)\b", style_hint or "", re.I):
        return
    words = len(re.findall(r"\S+", spoken_text or ""))
    if words < 6:
        return
    try:
        import wave
        with wave.open(wav_path, "rb") as w:
            dur = w.getnframes() / float(max(1, w.getframerate()))
        if dur <= 0.4:
            return
        wpm = words / (dur / 60.0)
        filters = [
            "silenceremove=start_periods=1:start_silence=0.05:start_threshold=-45dB:stop_periods=-1:stop_duration=0.45:stop_threshold=-42dB"
        ]
        if wpm < 134.0:
            tempo = min(1.18, max(1.05, 148.0 / max(60.0, wpm)))
            filters.append(f"atempo={tempo:.3f}")
        tmp_paced = wav_path + ".paced.wav"
        rc = subprocess.run(
            ["ffmpeg", "-y", "-i", wav_path, "-af", ",".join(filters), "-ar", "24000", "-ac", "1", "-c:a", "pcm_s16le", tmp_paced],
            stdout=subprocess.PIPE,
            stderr=subprocess.PIPE,
            timeout=60,
        )
        if rc.returncode == 0 and os.path.exists(tmp_paced) and os.path.getsize(tmp_paced) > 44:
            os.replace(tmp_paced, wav_path)
            print(f"[tts-generate] Pacing normalized (raw_wpm={wpm:.0f} -> target ~148-158 WPM)", flush=True)
        elif os.path.exists(tmp_paced):
            os.remove(tmp_paced)
    except Exception:
        pass


if gemini_speaker and try_gemini(gemini_speaker, effective_style, text):
    finalize_wav_pacing(out_wav, text, effective_style)
    sys.exit(0)
if try_edge_tts(text):
    finalize_wav_pacing(out_wav, text, effective_style)
    sys.exit(0)
if gemini_speaker is None and req_voice.startswith("edge_") and try_gemini("Kore" if is_female else "Puck", effective_style, text):
    finalize_wav_pacing(out_wav, text, effective_style)
    sys.exit(0)
if run_piper(text):
    finalize_wav_pacing(out_wav, text, effective_style)
    sys.exit(0)
sys.exit(1)
PY
