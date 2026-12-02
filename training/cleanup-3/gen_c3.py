"""Données de Ramage Cleanup 3 : les pièges où Cleanup 2 supprimait des mots qui portent le sens.

Constaté sur 452 vraies dictées (docs/cleanup-2.md, « Passages remis ») : listes à éléments parallèles prises
pour des répétitions, « non » qui nie pris pour une correction, sigles en majuscules pris pour « du », mots
isolés perdus, et deux montants dits à la suite dont il gardait le premier.

Le corpus (corpus/*.txt, textes propres écrits selon ../cleanup-2/CONVENTIONS.md) est bruité façon Parakeet
avec gen3.py, avec trois réglages :
- les virgules entre éléments d'une liste tombent moins souvent (Parakeet les met en général) ;
- les textes avec un « non » qui nie reçoivent plus souvent une vraie correction orale ailleurs (« jeudi,
  enfin non, vendredi ») : le modèle doit apprendre à distinguer les deux, sans oublier les corrections ;
- deux montants ou deux heures dits à la suite sans marqueur (« 300 €, 200 € par mois ») : la cible GARDE
  les deux. Sans « enfin », « non », « pardon »…, rien ne dit lequel est le bon ; restoreDropped remettrait
  de toute façon le chiffre supprimé.

Toute paire dont la cible supprime un mot que restore.py (CleanupModel.restoreDropped) remettrait est écartée,
dans les nouvelles données comme dans celles de Cleanup 2 rejouées : le modèle n'apprend plus de suppression
que l'app annulerait ensuite en recollant le passage dicté (sortie moins propre que s'il l'avait gardé).

    python gen_c3.py corpus ../cleanup-2/corpus ../cleanup-1/corpus data-v3 sortie [--seed 5]
"""
import json, random, sys
from pathlib import Path
import regex as re

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent / "cleanup-2"))
sys.path.insert(0, str(HERE.parent / "cleanup-1"))
import gen as g  # noqa: E402
import gen3  # noqa: E402
from restore import restore_dropped  # noqa: E402


def punct(text, rng, lang, p_comma):
    """gen3.parakeet_punct avec un taux de virgules perdues réglable."""
    toks = text.split(" ")
    out = []
    for idx, w in enumerate(toks):
        if re.search(r"[,;:]$", w) and rng.random() < p_comma:
            w = w[:-1]
        if w.endswith("?") and rng.random() < 0.25:
            w = w[:-1] + ("." if rng.random() < 0.5 else "")
        if idx == len(toks) - 1 and re.search(r"[.?!]$", w) and rng.random() < 0.35:
            w = re.sub(r"[.?!]+$", "", w)
        out.append(w)
    s = " ".join(x for x in out if x)
    if lang == "fr" and rng.random() < 0.5:
        s = re.sub(r" ([?!:;])", r"\1" if rng.random() < 0.6 else r" \1", s)
    if rng.random() < 0.12:
        ws = s.split(" ")
        cands = [i for i in range(2, len(ws) - 2) if not re.search(r"[.?!,;:…]$", ws[i])]
        if cands:
            ws[rng.choice(cands)] += "."
            s = " ".join(ws)
    if rng.random() < 0.15:
        s = re.sub(r"\. (\p{Lu})", lambda m: " " + (m.group(1).lower() if rng.random() < 0.5 else m.group(1)), s, count=1)
    return s


def make_raw(clean, lang, rng, p_comma=0.45, p_corr=0.10):
    """gen3.make_raw_parakeet, réglable. -> (dictée, cible) : la cible peut différer du texte propre si une
    correction orale est ajoutée (elle reste le texte propre) — ici elle est toujours le texte propre."""
    if rng.random() < 0.12:
        return clean
    text = clean
    if rng.random() < p_corr:
        c = g.add_correction(text, lang, rng)
        if c:
            text = c
    if rng.random() < 0.35:
        text, _ = g.verbalize(text, lang, rng, p_words=rng.choice([0.3, 0.6]))
    if rng.random() < 0.3:
        text = g.brand_noise(text, rng)
    text = punct(text, rng, lang, p_comma)
    words = text.split()
    nw = len(words)
    if lang == "fr" and rng.random() < 0.15:
        words, _ = gen3.det_restart(words, rng)
    if rng.random() < 0.15:
        words, _ = gen3.phrase_restart(words, rng)
    if rng.random() < 0.6:
        words = gen3.double_words(words, rng, rng.randint(1, max(1, nw // 40)))
    if rng.random() < 0.3:
        for _ in range(rng.randint(1, 2)):
            words.insert(rng.randint(1, max(1, len(words) - 1)), g.wchoice(rng, gen3.LIGHT_FILLERS[lang]))
    raw = re.sub(r"\s+", " ", " ".join(words)).strip()
    if raw[:1].islower() and rng.random() < 0.9:
        raw = raw[0].upper() + raw[1:]
    return raw


def restatement(clean, lang, rng):
    """« elle paye 300 €, 200 € par mois » : un montant, une heure ou un pourcentage dit deux fois de suite,
    sans marqueur de correction. La cible garde les deux valeurs."""
    cands = [c for c in g.slot_candidates(clean, lang) if c[0] in ("money", "time", "percent")]
    if not cands:
        return None
    kind, a, b, value = rng.choice(cands)
    wrong = g.alt_value(kind, value, lang, rng)
    if wrong == value:
        return None
    return clean[:a] + wrong + ", " + value + clean[b:]


def ok(raw, ref):
    return not restore_dropped(ref, raw)[1]


def chat(raw, clean):
    return {"messages": [{"role": "system", "content": g.SYSTEM}, {"role": "user", "content": raw},
                         {"role": "assistant", "content": clean}]}


def main():
    a = [x for x in sys.argv[1:] if not x.startswith("--")]
    corpus, corpus2, corpus1, v3, out = map(Path, a[:5])
    seed = int(sys.argv[sys.argv.index("--seed") + 1]) if "--seed" in sys.argv else 5
    rng = random.Random(seed)
    lines = g.load_lines(corpus)
    vocab = g.build_vocab(lines + g.load_lines(corpus2) + g.load_lines(corpus1))
    idx = list(range(len(lines)))
    rng.shuffle(idx)
    n_test = len(idx) * 10 // 100
    test_ids, valid_ids = set(idx[:n_test]), set(idx[n_test:n_test + n_test // 2])
    split = {"train": [], "valid": [], "test": []}
    dropped = 0
    for i, (lang, clean, src) in enumerate(lines):
        part = "test" if i in test_ids else "valid" if i in valid_ids else "train"
        p_comma = 0.15 if src in ("fr_listes", "fr_monologues_pieges") else 0.45
        p_corr = 0.35 if src == "fr_negations" else 0.15
        targets = [clean]
        if part == "train" and src in ("fr_mots_chiffres", "fr_monologues_pieges", "fr_listes"):
            r = restatement(clean, lang, rng)
            if r:
                targets.append(r)
        for ti, target in enumerate(targets):
            n = (6 if ti == 0 else 2) if part == "train" else 1
            made = 0
            for _ in range(n * 3):
                if made == n:
                    break
                raw = make_raw(target, lang, rng, p_comma, p_corr)
                if part == "train" and not ok(raw, target):
                    dropped += 1
                    continue
                split[part].append({**chat(raw, target), "lang": lang, "kind": [src] + (["deux valeurs"] if ti else [])})
                made += 1
            # Ancien bruit (sans ponctuation, hésitations) : une fois sur trois.
            if part == "train" and ti == 0 and rng.random() < 0.33:
                raw, _ = g.make_raw(target, lang, rng, vocab, [l[1] for l in lines if l[0] == lang])
                if ok(raw, target):
                    split[part].append({**chat(raw, target), "lang": lang, "kind": [src, "ancien bruit"]})
                else:
                    dropped += 1
    n_new = len(split["train"])
    # Données de Cleanup 2 rejouées (monologues, textes courts, données v2), filtrées de la même façon, pour
    # ne rien oublier : 1,5 fois plus que de nouveaux exemples.
    old = [json.loads(l) for l in open(v3 / "train.jsonl", encoding="utf-8")]
    rng.shuffle(old)
    kept = [r for r in old if ok(r["messages"][1]["content"], r["messages"][2]["content"])]
    for r in kept[:int(n_new * 1.5)]:
        split["train"].append({**r, "lang": "", "kind": ["v3"]})
    for l in open(v3 / "valid.jsonl", encoding="utf-8"):
        split["valid"].append({**json.loads(l), "lang": "", "kind": ["v3"]})
    out.mkdir(parents=True, exist_ok=True)
    for part, rows in split.items():
        rng.shuffle(rows)
        with open(out / f"{part}.jsonl", "w", encoding="utf-8") as f:
            for r in rows:
                f.write(json.dumps({"messages": r["messages"]}, ensure_ascii=False) + "\n")
        with open(out / f"{part}.meta.jsonl", "w", encoding="utf-8") as f:
            for r in rows:
                f.write(json.dumps({"raw": r["messages"][1]["content"], "ref": r["messages"][2]["content"],
                                    "lang": r["lang"], "kind": r["kind"]}, ensure_ascii=False) + "\n")
        print(part, len(rows))
    print("nouveaux exemples :", n_new, "· écartés (restore les remettrait) :", dropped,
          "· v3 rejoués :", min(len(kept), int(n_new * 1.5)), f"sur {len(kept)} gardés / {len(old)}")


if __name__ == "__main__":
    main()
