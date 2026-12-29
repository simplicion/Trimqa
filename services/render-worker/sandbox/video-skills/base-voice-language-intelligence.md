# Voice & Script Language Auto-Intelligence (BASE)

Detects Hindi, Hinglish, regional Indian languages, and English scripts automatically, and selects compatible Indian/multilingual TTS voice models so pronunciation is always native and crisp.

# Rules for All CLI Agents
- Inspect `REQUEST.json.prompt`, `REQUEST.json.instructions.voiceId`, `REQUEST.json.instructions.voiceStyle`, and the drafted narration `script.txt` BEFORE running `tts-generate`.
- `tts-generate` automatically detects Devanagari Hindi, Romanized Hinglish, regional Indian scripts (Tamil, Telugu, Bengali, Marathi, Gujarati, Kannada, Malayalam, Punjabi), Indian English, and US English, and overrides incompatible US-English Piper voices (`ryan`, `amy`, `lessac`) or Devanagari-only Piper (`rohan`, `pratham`, `priyamvada`).
- Recommended Indian voices: `gemini_in_ananya`, `gemini_in_kabir`, `gemini_in_aarav`, `gemini_in_meera`, `edge_in_neerja`, `edge_in_prabhat`, `edge_in_madhur`, `edge_in_swara`, or `--voice auto`.
- When the user wants Hinglish/Hindi spoken audio with English visuals/captions (e.g. "Hinglish language, keep text in English"), keep `script.txt` in natural conversational Hinglish/Hindi while rendering Remotion text/titles/UI in clean English.

