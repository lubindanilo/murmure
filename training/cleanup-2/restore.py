"""Référence Python de CleanupModel.restoreDropped (Sources/Murmure/AI/CleanupModel.swift) : on garde la ponctuation et les suppressions justifiées du
modèle, et on remet tout passage dicté qu'il a supprimé sans raison."""
import re, difflib, unicodedata

def fold(s):
    return ''.join(c for c in unicodedata.normalize('NFD', s.lower()) if unicodedata.category(c) != 'Mn').replace('’', "'")

WORD = re.compile(r"[^\W_]+['’]|[^\W_]+", re.U)

def split(s):
    """-> texte avant le premier mot, [[mot, séparateur qui suit]]"""
    ms = list(WORD.finditer(s))
    if not ms: return s, []
    out = []
    for k, m in enumerate(ms):
        end = ms[k + 1].start() if k + 1 < len(ms) else len(s)
        out.append([m.group(), s[m.end():end]])
    return s[:ms[0].start()], out

FILLERS = {'euh', 'heu', 'hum', 'hmm', 'bah', 'ben', 'genre', 'hein', 'ouais', 'quoi', 'voila', 'vois', 'um', 'uh',
           'like', 'bon', 'machin', 'truc', 'trucs', 'etc', 'bref', 'mec', 'capte'}
MARKERS = {'enfin', 'non', 'pardon', 'plutot', 'attends', 'fait', 'dire', 'trompe', 'mean', 'sorry', 'no', 'wait',
           'actually', 'rather'}
FUNC = set("le la les l' un une des de d' du au aux a à et ou que qu' qui il elle ils elles je j' tu t' on nous vous "
           "ce c' ça ca cet cette ces se s' en y est mon ma mes ton ta tes son sa ses leur pour par sur dans avec me "
           "m' lui moi toi te mais donc si the an of to and or it i you we he she they that this is in at for with but "
           "so as".split())
PROTECTED = {'pas', 'ne', "n'", 'non', 'jamais', 'sans', 'aucun', 'aucune', 'rien', 'not', "don'", 'never', 'no'}
HESITATIONS = {'euh', 'heu', 'hum', 'hmm', 'um', 'uh', 'uhm', 'erm', 'er'}
# Mots dits devenus symboles (« lubin arobase gmail point com », « 200 euros » → « 200 € »).
SYMBOLS = {'arobase': '@', 'arrobase': '@', 'at': '@', 'point': '.', 'dot': '.', 'tiret': '-', 'dash': '-', 'hyphen': '-',
           'underscore': '_', 'slash': '/', 'euros': '€', 'euro': '€', 'dollars': '$', 'dollar': '$', 'pounds': '£',
           'pourcent': '%', 'percent': '%', 'virgule': ','}
# Mots-nombres et unités d'heure : remplacés par des chiffres (mêmes listes que CleanupModel.units et .scales).
NUMW = set('''zero un une deux trois quatre cinq six sept huit neuf dix onze douze treize quatorze quinze seize vingt
vingts trente quarante cinquante soixante premier premiere midi minuit demie demi quart one two three four five seven
eight nine ten eleven twelve thirteen fourteen fifteen sixteen seventeen eighteen nineteen twenty thirty forty fifty
sixty seventy eighty ninety oh noon midnight first second third fourth fifth sixth seventh eighth ninth tenth eleventh
twelfth thirteenth fourteenth fifteenth sixteenth seventeenth eighteenth nineteenth twentieth thirtieth half quarter
cent cents hundred mille thousand k million millions milliard milliards billion heures heure pm am clock'''.split())
PUNCT = re.compile(r'[,.;!?…]')

def ed(a, b):
    prev = list(range(len(b) + 1))
    for i, ca in enumerate(a, 1):
        cur = [i]
        for j, cb in enumerate(b, 1): cur.append(min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (ca != cb)))
        prev = cur
    return prev[-1]

def similar(a, b):
    if a == b: return True
    if len(a) >= 4 and len(b) >= 4 and (a[:4] == b[:4] or ed(a, b) <= 1): return True
    return min(len(a), len(b)) >= 5 and (a in b or b in a)

def is_caps(w): return len(w) >= 2 and w.upper() == w and w.lower() != w

def is_marker(A, R, k):
    """Marqueur de correction orale. « non » / « no » seulement ponctué ou collé à une hésitation ou un autre
    marqueur (« enfin non », « euh non », « no sorry »), pas dans « des MCP non officiels »."""
    w = A[k]
    if w not in MARKERS: return False
    if w in ('non', 'no'):
        return bool(PUNCT.search(R[k][1]) or (k > 0 and PUNCT.search(R[k - 1][1]))
                    or (k > 0 and A[k - 1] in FILLERS | MARKERS | HESITATIONS)
                    or (k + 1 < len(A) and A[k + 1] in MARKERS - {'non', 'no'}))
    if w == 'fait': return k > 0 and A[k - 1] == 'en'
    if w == 'dire': return k > 0 and A[k - 1] == 'veux'
    return True

def unexplained(A, R, i1, i2, O, j1, j2):
    """Mots dictés supprimés par le modèle sans raison (vide si la suppression est un nettoyage)."""
    span = A[i1:i2]; n = i2 - i1
    bwords = [fold(w) for w, _ in O[j1:j2]]
    # Ce que le modèle a écrit à cet endroit : mots voisins et ponctuation (« @ », « € », « 15h »).
    local = ''.join(w + sep for w, sep in O[max(0, j1 - 2):j2 + 2])
    joined = ''.join(bwords).replace("'", '')
    # « hyper stack » → « Hyperstack »
    if bwords and ''.join(span).replace("'", '') == joined: return []
    # Reprise mot pour mot juste avant ou juste après.
    if A[max(0, i1 - n):i1] == span or A[i2:i2 + n] == span: return []
    # Correction orale : tout ce qui précède le dernier marqueur est corrigé. « non » ne compte que ponctué
    # (« vendredi, non, jeudi »), pas dans « des MCP non officiels ».
    cut = -1
    for k in range(i1, i2):
        if is_marker(A, R, k): cut = k
    if any(is_marker(A, R, k) for k in range(i2, min(len(A), i2 + 2))): cut = i2 - 1
    after = A[i2:i2 + n + 8]; before = A[max(0, i1 - n - 3):i1]
    has_digits = re.search(r'\d', local) is not None
    bad = []
    for k in range(i1, i2):
        w = A[k]
        if k <= cut or w in FILLERS or w in HESITATIONS or (w in MARKERS and w not in ('non', 'no')): continue
        if w == 'tout' and k > 0 and A[k - 1] == 'et': continue                      # « et tout »
        if w == 'tu' and k + 1 < len(A) and A[k + 1] in ('vois', 'sais'): continue   # « tu vois », « tu sais »
        if w == 'sais' and k > 0 and (A[k - 1] == 'tu' or A[k - 1:k + 2] == ['je', 'sais', 'pas']): continue
        if w == 'je' and A[k + 1:k + 3] == ['sais', 'pas']: continue                 # « je sais pas (trop) »
        if w == 'pas' and A[max(0, k - 2):k] == ['je', 'sais']: continue
        if w == 'trop' and A[max(0, k - 2):k] == ['sais', 'pas']: continue
        if w in ("t'", 'as') and 'capte' in A[k:k + 3]: continue                    # « t'as capté »
        if (w == 'va' and A[k + 1:k + 2] == ['dire']) or (w == 'dire' and A[max(0, k - 1):k] == ['va']): continue
        if len(w) == 1 and not w.isdigit(): continue                                 # « l l'utilise »
        if w in NUMW and has_digits: continue                                         # « trois » → « 3 »
        if w in SYMBOLS and SYMBOLS[w] in local: continue                              # « arobase » → « @ »
        if w.isdigit():
            if w in A[max(0, k - 2):k] or w in A[k + 1:k + 3]: continue
            bad.append(R[k][0]); continue
        caps = is_caps(R[k][0])
        bare = w.replace("'", '')
        if len(bare) >= 2 and not caps and bare in joined: continue
        if not caps and w in FUNC: continue
        if any(similar(w, x) for x in after + before) and (w not in PROTECTED or w in after[:n + 2] or w in before):
            continue
        bad.append(R[k][0])
    return bad

def restore_dropped(out, raw):
    """-> (sortie avec les passages remis, mots remis)"""
    rl, R = split(raw); ol, O = split(out)
    A = [fold(w) for w, _ in R]; B = [fold(w) for w, _ in O]
    res = []  # [mot, séparateur, 'o' (sortie) ou 'r' (dictée), mot dicté aligné]
    restored = []
    for tag, i1, i2, j1, j2 in difflib.SequenceMatcher(a=A, b=B, autojunk=False).get_opcodes():
        if tag == 'equal':
            for k in range(j2 - j1): res.append([O[j1 + k][0], O[j1 + k][1], 'o', R[i1 + k][0]])
        elif (j2 - j1) - (i2 - i1) >= 3:
            # Le modèle a écrit au moins trois mots de plus que la dictée à cet endroit : il invente ou recopie
            # un autre passage (« I » → « I'm going to go to the gym »). On garde ce qui a été dicté.
            restored.append('+' + ' '.join(w for w, _ in O[j1:j2]))
            if res and i1 > 0: res[-1][1] = R[i1 - 1][1]
            for k in range(i1, i2):
                if A[k] not in HESITATIONS: res.append([R[k][0], R[k][1], 'r', R[k][0]])
        elif tag == 'insert':
            for k in range(j1, j2): res.append([O[k][0], O[k][1], 'o', None])
        else:
            bad = unexplained(A, R, i1, i2, O, j1, j2)
            if not bad:
                for k in range(j1, j2): res.append([O[k][0], O[k][1], 'o', None])
            else:
                restored.append(' '.join(bad))
                if res and i1 > 0: res[-1][1] = R[i1 - 1][1]
                for k in range(i1, i2):
                    if A[k] not in HESITATIONS: res.append([R[k][0], R[k][1], 'r', R[k][0]])
    if not restored: return out, restored
    s = ol if ol.strip() or not rl.strip() else rl
    prev_end, prev_src = True, 'o'
    for idx, (w, sep, src, rw) in enumerate(res):
        if idx == 0:
            if w[0].islower() and (out[:1].isupper() or raw[:1].isupper()): w = w[0].upper() + w[1:]
        elif prev_src == 'r' and src == 'o' and rw is not None and not prev_end and w[:1].isupper() and rw[:1].islower():
            w = rw  # le modèle avait mis un point à la place du passage remis
        prev_src = src
        s += w + sep
        prev_end = re.search(r'[.!?…]\s*$', sep) is not None
    return re.sub(r' {2,}', ' ', s).strip(), restored


if __name__ == "__main__":
    # python restore.py paires.jsonl : une ligne {"raw", "out"} par entrée, affiche la sortie avec les passages
    # remis (comparaison avec Murmure --guardtest).
    import json, sys
    for line in open(sys.argv[1], encoding="utf-8"):
        if line.strip():
            o = json.loads(line)
            print(restore_dropped(o["out"], o["raw"])[0])
