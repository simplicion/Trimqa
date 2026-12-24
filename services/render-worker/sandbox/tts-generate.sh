#!/usr/bin/env bash
set -euo pipefail

VOICE="ryan"
TEXT=""
TEXT_FILE=""
OUT="/workspace/out/voice.wav"

while [[ $# -gt 0 ]]; do
  case "$1" in
    --voice) VOICE="$2"; shift 2 ;;
    --text) TEXT="$2"; shift 2 ;;
    --text-file) TEXT_FILE="$2"; shift 2 ;;
    --out) OUT="$2"; shift 2 ;;
    *) echo "Unknown arg: $1" >&2; exit 2 ;;
  esac
done

case "${VOICE}" in
  ryan)   MODEL="/opt/piper-voices/en_US-ryan-medium.onnx" ;;
  amy)    MODEL="/opt/piper-voices/en_US-amy-medium.onnx" ;;
  lessac) MODEL="/opt/piper-voices/en_US-lessac-medium.onnx" ;;
  rohan|hindi) MODEL="/opt/piper-voices/hi_IN-rohan-medium.onnx" ;;
  *)      MODEL="/opt/piper-voices/en_US-ryan-medium.onnx" ;;
esac

mkdir -p "$(dirname "${OUT}")"
if [[ -n "${TEXT_FILE}" ]]; then
  /opt/piper/piper --model "${MODEL}" --output_file "${OUT}" < "${TEXT_FILE}"
elif [[ -n "${TEXT}" ]]; then
  printf '%s\n' "${TEXT}" | /opt/piper/piper --model "${MODEL}" --output_file "${OUT}"
else
  /opt/piper/piper --model "${MODEL}" --output_file "${OUT}"
fi
