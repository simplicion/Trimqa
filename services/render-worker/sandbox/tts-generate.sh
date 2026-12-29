#!/usr/bin/env bash
set -euo pipefail

VOICE="auto"
STYLE=""
TEXT=""
TEXT_FILE=""
OUT="/workspace/out/voice.wav"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --voice) VOICE="$2"; shift 2 ;;
    --style) STYLE="$2"; shift 2 ;;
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
OUT_WAV="${OUT}"
export REQUESTED_VOICE REQUESTED_STYLE INPUT_TEXT OUT_WAV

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
    "yaha", "waha", "kuch", "bahut", "bohot", "sirf", "jaise", "kyu", "kyon",
    "hota", "hoti", "hote", "karna", "karein", "milta", "sakta", "sakte",
    "chahiye", "apna", "apne", "apni", "mera", "tera", "hamara", "tumhara",
    "unka", "iska", "sabse", "pehle", "baad", "din", "raat", "kaam", "accha",
    "achha", "bilkul", "zaroor", "ekdum", "lekin", "phir", "yeh", "woh", "iska",
    "uska", "namaste", "dosto",
}

REGIONAL_RANGES = [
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

FEMALE_VOICES = {
    "amy", "priyamvada", "edge_in_neerja", "edge_in_swara",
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
elif req_voice.startswith("edge_"):
    gemini_speaker = None

if not effective_style:
    if lang_kind == "hinglish":
        effective_style = "Speak in crisp, natural conversational Indian Hinglish tone; pronounce Hindi words authentically and English words clearly."
    elif lang_kind == "devanagari":
        effective_style = "Speak in clear, natural conversational Hindi with authentic Indian pronunciation."
    elif lang_kind == "regional_indic" and regional_info:
        effective_style = f"Speak clearly and naturally in {regional_info[0]} with native Indian accent."
    elif lang_kind == "indian_en" or req_voice.startswith("gemini_in_"):
        effective_style = "Speak in warm, crisp modern Indian English studio tone."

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
            content_obj = {"type": "text", "text": body_text}
            if style:
                content_obj["annotations"] = [{"type": "speech_metadata", "style": style}]
            payload = {
                "model": "gemini-3.8-flash-tts",
                "input": [{"type": "user_input", "content": [content_obj]}],
                "response_format": {"type": "audio"},
                "generation_config": {"speech_config": [{"voice": speaker}]},
                "store": False,
            }
            req = urllib.request.Request(
                "https://generativelanguage.googleapis.com/v1beta/interactions",
                data=json.dumps(payload).encode("utf-8"),
                headers={"x-goog-api-key": api_key, "Content-Type": "application/json"},
                method="POST",
            )
            with urllib.request.urlopen(req, timeout=60) as r:
                data = json.loads(r.read().decode("utf-8"))
                for step in data.get("steps", []):
                    for c in step.get("content", []):
                        if c.get("type") == "audio" and c.get("data"):
                            wav_bytes = base64.b64decode(c["data"])
                            with open(out_wav, "wb") as f:
                                f.write(wav_bytes)
                            print(f"[tts-generate] Gemini TTS BYOK ({speaker}, lang={lang_kind}) -> {out_wav}", flush=True)
                            return True
        except Exception as exc:
            print(f"[tts-generate] Gemini BYOK error: {exc}", file=sys.stderr)
    return False

def pick_edge_voice() -> str:
    explicit_edge = {
        "edge_in_prabhat": "en-IN-PrabhatNeural",
        "edge_in_neerja": "en-IN-NeerjaNeural",
        "edge_in_madhur": "hi-IN-MadhurNeural",
        "edge_in_swara": "hi-IN-SwaraNeural",
    }
    if req_voice in explicit_edge:
        return explicit_edge[req_voice]
    if lang_kind == "regional_indic" and regional_info:
        return regional_info[2] if is_female else regional_info[1]
    if lang_kind == "devanagari":
        return "hi-IN-SwaraNeural" if is_female else "hi-IN-MadhurNeural"
    if lang_kind == "hinglish":
        return "en-IN-NeerjaNeural" if is_female else "en-IN-PrabhatNeural"
    if lang_kind == "indian_en" or req_voice.startswith("gemini_in_"):
        return "en-IN-NeerjaNeural" if is_female else "en-IN-PrabhatNeural"
    return "en-US-AvaNeural" if is_female else "en-US-AndrewNeural"

def try_edge_tts(body_text: str) -> bool:
    edge_bin = "/opt/whisper-venv/bin/edge-tts"
    if not os.path.exists(edge_bin):
        return False
    voice_name = pick_edge_voice()
    tmp_mp3 = out_wav + ".edge.mp3"
    try:
        rc = subprocess.run(
            [edge_bin, "--voice", voice_name, "--text", body_text, "--write-media", tmp_mp3],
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

if gemini_speaker and try_gemini(gemini_speaker, effective_style, text):
    sys.exit(0)
if try_edge_tts(text):
    sys.exit(0)
if gemini_speaker is None and req_voice.startswith("edge_") and try_gemini("Kore" if is_female else "Puck", effective_style, text):
    sys.exit(0)
if run_piper(text):
    sys.exit(0)
sys.exit(1)
PY
