---
slug: base-voice-language-intelligence
name: Voice & Script Language Auto-Intelligence
category: base
isBase: true
tags: base, voice, tts, hinglish, hindi, indian, language, whisper
---

# Voice & Script Language Auto-Intelligence (BASE — ALL CLI AGENTS)
- Inspect the prompt, script text, and project language settings BEFORE invoking `tts-generate`.
- Detect whether narration is Pure English, Indian English, **Hinglish (Romanized Hindi + English)**, Devanagari Hindi, or another regional Indian language (Tamil, Telugu, Bengali, Marathi, Gujarati, Kannada, Malayalam, Punjabi).
- **Incompatible Voice Override Rule:** NEVER feed Hindi, Hinglish, or Indian regional scripts into monolingual US-English Piper voices (`ryan`, `amy`, `lessac`) — even if `REQUEST.json.instructions.voiceId` defaults to a non-compatible ID — and NEVER feed Romanized Hinglish into Devanagari-only Piper `rohan`. Always select `auto` OR an Indian/multilingual voice (`gemini_in_kabir`, `gemini_in_ananya`, `gemini_in_aarav`, `gemini_in_meera`, `edge_in_prabhat`, `edge_in_neerja`, `edge_in_madhur`, `edge_in_swara`) and pass an explicit `--style` direction matching the dialect.
- **Hinglish Natural Pronunciation:** Keep Hinglish conversational; pass `--style "Speak in crisp natural conversational Indian Hinglish tone with authentic Hindi pronunciation and clear English technical words"`. Spell rupees/symbols cleanly if needed.
- **English On-Screen Text Rule:** If the prompt requests Hinglish/Hindi audio with English on-screen text (e.g. `"use Hinglish language keep text in english"`), generate spoken script in natural Hinglish while rendering all Remotion headlines, cards, and UI labels in crisp English.
