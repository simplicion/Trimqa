---
slug: tonejs-and-procedural-sfx
name: Tone.js & Procedural Foley / Risers / Ambient Beds
category: audio_voice
isBase: false
tags: tonejs, sfx-synth, audio, riser, boom, foley, ambience, synth
---

# Procedural Audio Synthesis (`/usr/local/bin/sfx-synth` + `tone`)
- Never fail audio design due to missing stock SFX files! Generate deterministic 48kHz stereo WAVs instantaneously using `/usr/local/bin/sfx-synth --preset <name> --out /workspace/project/public/<name>.wav --duration <sec>`:
  - Transition/UI presets: `whoosh`, `riser`, `boom`, `chime`, `click`, `arp`
  - Atmospheric beds: `wind_bed`, `desert_drone`, `fire_crackle`, `water_stream`
- Trigger them accurately in Remotion using `<Audio src={staticFile("...")} volume={0.35} />` inside `<Sequence from={beatFrame}>`, ducking background beds `-18dB` to `-22dB` below narration.
- If synthesizing custom Web Audio sequences via `tone` (`Tone.Offline`), prefer `sfx-synth` for zero-latency deterministic WAV output.
