"""Chiffres d'un passage de `Ramage --cleanuptest` (sortie de l'app : réparation, passages remis, garde-fou et
replis compris), contre les références si le banc en a.

    Ramage --cleanuptest banc.jsonl --cleanup-model m.gguf --dump sorties.jsonl > sortie.txt
    python score.py sortie.txt [banc.jsonl]

Affiche : dictées, médiane / p90 / max du temps, replis, dictées avec un passage remis (restoreDropped), et
avec des références : identiques, WER strict (mots + ponctuation + casse), WER contenu (minuscules, sans
ponctuation), en moyenne par dictée et sur l'ensemble des mots.
"""
import json, sys
from pathlib import Path
import regex as re

sys.path.insert(0, str(Path(__file__).resolve().parent.parent / "cleanup-2"))
from evaluate import toks_strict, toks_content, edit  # noqa: E402

LINE = re.compile(r"^#(\d+) \[([\d.]+) s\]( \[repli : [^\]]*\])?( \[remis : (.*?)\])? (.*)$")


def parse(path):
    rows = {}
    for line in open(path, encoding="utf-8"):
        m = LINE.match(line.rstrip("\n"))
        if m:
            rows[int(m.group(1))] = {"t": float(m.group(2)), "repli": bool(m.group(3)),
                                     "remis": m.group(5) or "", "text": m.group(6)}
    return [rows[k] for k in sorted(rows)]


def score(out_path, bench=None):
    rows = parse(out_path)
    ts = sorted(r["t"] for r in rows)
    res = {"n": len(rows), "median": ts[len(ts) // 2], "p90": ts[int(len(ts) * 0.9)], "max": ts[-1],
           "replis": sum(r["repli"] for r in rows), "remis": sum(bool(r["remis"]) for r in rows)}
    if bench:
        refs = [json.loads(l)["ref"] for l in open(bench, encoding="utf-8") if l.strip()]
        assert len(refs) == len(rows), (len(refs), len(rows))
        res["exact"] = sum(r["text"] == ref for r, ref in zip(rows, refs))
        for name, tok in (("wer", toks_strict), ("wer_contenu", toks_content)):
            errs = [edit(tok(r["text"]), tok(ref)) for r, ref in zip(rows, refs)]
            lens = [max(1, len(tok(ref))) for ref in refs]
            res[name] = sum(errs) / sum(lens)
    return res


if __name__ == "__main__":
    r = score(sys.argv[1], sys.argv[2] if len(sys.argv) > 2 else None)
    print(json.dumps({k: round(v, 4) if isinstance(v, float) else v for k, v in r.items()}, ensure_ascii=False))
