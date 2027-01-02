---
slug: 3d-blocky-story-engine
name: Blocky 3D Story Engine (/opt/rbx-studio)
category: 3d_cgi
isBase: false
tags: rbx, roblox, blocky, 3d-story, avatars, sets, storyboard, remotion
---

# Blocky 3D Story Engine (`/opt/rbx-studio` & `/usr/local/bin/rbx-render`)
- Use `/opt/rbx-studio` via `/usr/local/bin/rbx-render --project-dir /workspace/rbx-project --project-name story` whenever creating stylized blocky 3D story shorts or multi-character narrative worlds.
- **Zero Interactive Gates:** Generate narration script (`script.txt`), synthesize speech via `/usr/local/bin/tts-generate`, align words via `/usr/local/bin/align-words`, tighten dead pauses via `/usr/local/bin/tighten-pauses` (which shifts `words.json` timestamps and `speech_end` in sync with the tightened WAV), write `cast.json` + `story.json` using the post-tightened `words.json`, and mix SFX via `/usr/local/bin/mix-audio --sfx-dir /opt/sfx-library` autonomously in one pass.
- Built-in 9 registered 3D set IDs (`sets/*.ts`): `aerialKingdoms`, `fireCourtyard`, `waterCourtyard`, `kitchen`, `nightField`, `tabletPlaza`, `fireStreet`, `waterStreet`, `volcano` plus procedural `relief` textures, VFX, dynamic camera keyframes, and bold `Poppins-Bold` word captions.
- Before final MP4 encode, optionally run `rbx-render --storyboard` (creates `/workspace/out/storyboard.jpg` via `/usr/local/bin/board-sheet`) or `--gl=swangle` directly.
