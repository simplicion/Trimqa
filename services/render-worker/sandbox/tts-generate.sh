#!/usr/bin/env bash
set -euo pipefail

VOICE="ryan"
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

LOWER_VOICE="$(echo "${VOICE}" | tr '[:upper:]' '[:lower:]')"
GEMINI_SPEAKER=""
case "${LOWER_VOICE}" in
  gemini_kore|kore)       GEMINI_SPEAKER="Kore" ;;
  gemini_puck|puck)       GEMINI_SPEAKER="Puck" ;;
  gemini_charon|charon)   GEMINI_SPEAKER="Charon" ;;
  gemini_aoede|aoede)     GEMINI_SPEAKER="Aoede" ;;
  gemini_fenrir|fenrir)   GEMINI_SPEAKER="Fenrir" ;;
  gemini_sulafat|sulafat) GEMINI_SPEAKER="Sulafat" ;;
esac

if [[ -n "${GEMINI_SPEAKER}" ]]; then
  INPUT_TEXT=""
  if [[ -n "${TEXT_FILE}" ]]; then
    INPUT_TEXT="$(cat "${TEXT_FILE}")"
  elif [[ -n "${TEXT}" ]]; then
    INPUT_TEXT="${TEXT}"
  else
    INPUT_TEXT="$(cat)"
  fi

  if GEMINI_SPEAKER="${GEMINI_SPEAKER}" GEMINI_STYLE="${STYLE}" GEMINI_TEXT="${INPUT_TEXT}" OUT_WAV="${OUT}" python3 - <<'PY'
import base64, http.client, json, os, socket, sys, urllib.request

speaker = os.environ["GEMINI_SPEAKER"]
style = os.environ.get("GEMINI_STYLE", "").strip()
text = os.environ["GEMINI_TEXT"].strip()
out_wav = os.environ["OUT_WAV"]

if not text:
    sys.exit(2)

# Path 1: Per-job host Unix socket TTS relay (keeps server GEMINI_API_KEY isolated on host)
sock_path = "/workspace/.tts.sock"
if os.path.exists(sock_path):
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
    body = json.dumps({"voice": speaker, "style": style, "text": text})
    conn.request("POST", "/tts", body=body, headers={"Content-Type": "application/json"})
    resp = conn.getresponse()
    raw = resp.read()
    if resp.status == 200 and len(raw) > 44:
        with open(out_wav, "wb") as f:
            f.write(raw)
        print(f"[tts-generate] Gemini 3.8 Flash TTS ({speaker}) -> {out_wav} ({len(raw)} bytes)")
        sys.exit(0)
    print(f"[tts-generate] Gemini relay returned {resp.status}: {raw[:200]!r}", file=sys.stderr)

# Path 2: User's own BYOK GEMINI_API_KEY inside container
api_key = os.environ.get("GEMINI_API_KEY", "").strip()
if api_key:
    content_obj = {"type": "text", "text": text}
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
                    print(f"[tts-generate] Gemini 3.8 Flash TTS BYOK ({speaker}) -> {out_wav} ({len(wav_bytes)} bytes)")
                    sys.exit(0)

sys.exit(1)
PY
  then
    exit 0
  fi
  echo "[tts-generate] Gemini TTS unavailable, falling back to local Piper neural voice." >&2
  VOICE="ryan"
fi

case "${VOICE}" in
  ryan)        MODEL="/opt/piper-voices/en_US-ryan-medium.onnx" ;;
  amy)         MODEL="/opt/piper-voices/en_US-amy-medium.onnx" ;;
  lessac)      MODEL="/opt/piper-voices/en_US-lessac-medium.onnx" ;;
  rohan|hindi) MODEL="/opt/piper-voices/hi_IN-rohan-medium.onnx" ;;
  *)           MODEL="/opt/piper-voices/en_US-ryan-medium.onnx" ;;
esac

if [[ -n "${TEXT_FILE}" ]]; then
  /opt/whisper-venv/bin/python3 -m piper --model "${MODEL}" --output_file "${OUT}" < "${TEXT_FILE}"
elif [[ -n "${TEXT}" ]]; then
  printf '%s\n' "${TEXT}" | /opt/whisper-venv/bin/python3 -m piper --model "${MODEL}" --output_file "${OUT}"
else
  /opt/whisper-venv/bin/python3 -m piper --model "${MODEL}" --output_file "${OUT}"
fi
