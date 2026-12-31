"""Checks a Shorts script against viral cadence targets (word count, sentence lengths, punchiness).
usage: script-check <script.txt> [--family world|timetravel]
"""
import glob
import hashlib
import json
import os
import re
import statistics as st
import sys

WORD = r"[A-Za-z0-9'-]+"
def norm(t): return t.replace("’", "'").replace("‘", "'")
def words_of(t): return re.findall(WORD, norm(t).lower())
def sentences(t): return [s.strip() for s in re.split(r"(?<=[.!?…])[”\"]?\s+", t) if re.search(r"[A-Za-z]", s)]
def grams(t, n=5):
    out = []
    for s in sentences(norm(t)):
        w = words_of(s)
        out += [" ".join(w[i : i + n]) for i in range(len(w) - n + 1)]
    return out
def h(g): return hashlib.sha1(g.encode()).hexdigest()[:12]

args = sys.argv[1:]
family = None
if "--family" in args:
    i = args.index("--family")
    family = args[i + 1]
    del args[i : i + 2]
if not args:
    raise SystemExit(__doc__)

text = norm(open(args[0], encoding="utf-8").read().strip())
ngf = "/opt/rbx-studio/lab/samples_ngrams.json"
w = words_of(text)
sents = sentences(text) or [text]
lens = [max(1, len(words_of(s))) for s in sents]
low = text.lower()
if family is None:
    family = "world" if low.startswith("in this world") else ("timetravel" if low.startswith("i ") else "world")

RANGES = {
    "world": {"words": (175, 205), "sentences": (25, 36), "median sentence": (5, 7), "longest sentence": (14, 22), "short <=4w %": (22, 41)},
    "timetravel": {"words": (170, 205), "sentences": (16, 25), "median sentence": (8, 11), "longest sentence": (16, 22), "short <=4w %": (14, 28)},
}[family]
got = {
    "words": len(w),
    "sentences": len(sents),
    "median sentence": st.median(lens),
    "longest sentence": max(lens),
    "short <=4w %": round(sum(1 for x in lens if x <= 4) / len(lens) * 100),
}
print(f"[script-check] {family} (~{len(w)/188*60:.0f}s @ 188wpm): {got}")
if os.path.exists(ngf):
    table = json.load(open(ngf))["hashes"]
    bad = [g for g in grams(text) if table.get(h(g)) == 1]
    if bad:
        print(f"[script-check] WARN shared 5-gram overlap: {bad[:4]}")
