"""Adopts selected split WAV clips into the target SFX directory and updates credits.json + usage.md.
usage: sfx-adopt <pack_dir> <sfx_dir> <picks.json>
"""
import json
import os
import sys
import wave
import numpy as np

pack, out, picks_path = sys.argv[1:4]
picks = json.load(open(picks_path, encoding="utf-8"))
cred_path = os.path.join(out, "credits.json")
credits = json.load(open(cred_path, encoding="utf-8")) if os.path.exists(cred_path) else {}

for p in picks:
    with wave.open(os.path.join(pack, f"{p['n']:03d}.wav")) as w:
        sr = w.getframerate()
        a = np.frombuffer(w.readframes(w.getnframes()), np.int16).astype(np.float32) / 32768
    if p.get("trim_end"):
        a = a[: int(p["trim_end"] * sr)]
    f = min(len(a) // 2, int(0.006 * sr))
    a = a.copy()
    if f > 0:
        a[:f] *= np.linspace(0, 1, f)
        a[-f:] *= np.linspace(1, 0, f)
    a = a / max(1e-6, float(np.abs(a).max())) * 0.9
    with wave.open(os.path.join(out, p["name"] + ".wav"), "wb") as o:
        o.setnchannels(1)
        o.setsampwidth(2)
        o.setframerate(sr)
        o.writeframes((a * 32767).astype(np.int16).tobytes())
    credits[p["name"]] = {
        "title": f"clip {p['n']} of {os.path.basename(os.path.normpath(pack))}",
        "creator": p.get("creator", "custom"),
        "licence": p.get("licence", "custom"),
        "kind": p.get("kind", "oneshot"),
        "seconds": round(len(a) / sr, 2),
        "what": p["what"],
        "where": p["where"],
    }
    print(f"[sfx-adopt] {p['name']} ({len(a)/sr:.2f}s) <- clip {p['n']}")

json.dump(credits, open(cred_path, "w", encoding="utf-8"), indent=1, ensure_ascii=False)
print(f"[sfx-adopt] updated {cred_path} ({len(credits)} sounds)")
