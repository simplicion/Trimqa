---
slug: audio-pacing-sfx-mastering
name: Audio Pause-Tightening, Word Alignment & 28-Sound SFX Mix
category: audio_voice
isBase: false
tags: audio, align-words, tighten-pauses, mix-audio, sfx, voice-check, urdu
---

# Audio Pause-Tightening, Alignment & SFX Mix (`/usr/local/bin/` + `/opt/sfx-library`)
- `/usr/local/bin/align-words <wav> <script.txt> <words.json>`: Generates exact script-aligned word timestamps using offline Whisper `base` (`/opt/whisper-models`) AFTER `tts-generate` completes any pacing/WPM adjustment.
- `/usr/local/bin/tighten-pauses <in.wav> <words.json> <out.wav> --target 0.36`: Shortens long silent gaps without slicing syllables so Shorts maintain punchy `~180+ WPM` pacing, and automatically shifts `words.json` (or `--out-words`) + `speech_end` to stay sample-accurate with `<out.wav>`. Always consume this post-tightened `words.json` for `captions.json`, `subtitles.ass`, and `mix-audio`.
- `/usr/local/bin/voice-check` & `/usr/local/bin/voice-profile`: Inspects WPM, median pause, RMS, clipping, and pitch spread.
- `/usr/local/bin/mix-audio <vo.wav> <words.json> <mix.wav> --sounds sounds.json --sfx-dir /opt/sfx-library`: Combines narration, bed music/chords, ducked CC0 loops (`rain_light`, `rain_heavy`, `fire`, `crowd_*`), risers timed by `lead` seconds, and 18 punctuation WAVs (`whoosh_*`, `pop_*`, `riser*`, `click`, `transition`, `money`, `camera_shutter`, `clock_tick`).
- `/usr/local/bin/tts-generate` natively supports **Urdu** (`[؀-ۿ]`, `edge_ur_asad`/`edge_ur_uzma`/`urdu`) and **Roman Urdu/Hinglish** alongside Hindi, English, and regional Indian voices.
