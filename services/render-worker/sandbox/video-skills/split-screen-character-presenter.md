# Split-Screen UI + Talking Character

Top 58% animated workflow/screencast UI mockup + bottom 42% blinking & lip-synced 2D presenter character card.

# Split-Screen UI + Talking Character Presenter
- Layout (9:16): allocate Top ~58% to clean interactive UI cards / step checklists / simulated connector flows, and Bottom ~40% to a rounded presenter stage housing `<SpeakingCharacter />` or character artwork.
- Character Acting: sync mouth open/closed phoneme shapes strictly to `captions.json` word intervals, add natural blinks every ~90 frames, idle head bob via `Math.sin(frame * 0.1)`, and star-eye/bounce reactions on hook beats.
- Only use speaking character presenters for `script` or `voice` mode (never obscure uploaded camera `video` clips).
