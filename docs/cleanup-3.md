# Ramage Cleanup 3

Troisième passe d'entraînement du petit modèle local qui nettoie la dictée simple (voir
[cleanup-1.md](cleanup-1.md) et [cleanup-2.md](cleanup-2.md)). Même base (Qwen2.5-0.5B-Instruct), même prompt
de 20 tokens, même fichier Q6_K de 505 736 384 octets : **la vitesse ne bouge pas**. Ce qui change : le modèle
supprime moins de mots qui portent le sens, donc `CleanupModel.restoreDropped` a moins de passages à remettre.

Publié le 2 décembre 2026 sur la release
[models-cleanup-3](https://github.com/lubindanilo/murmure-releases/releases/tag/models-cleanup-3) (prérelease :
elle ne devient jamais « latest »), `murmure-cleanup-3.gguf`, SHA-256 `34e21727…b0fd310707`. L'app l'utilise à
partir de la version 0.9.3 : au premier lancement, elle le télécharge (506 Mo) et garde les règles en attendant.
L'ancien `murmure-cleanup-2.gguf` reste sur le disque, inutilisé.

## Pourquoi

Rejoué sur 452 vraies dictées (27 novembre au 2 décembre), Cleanup 2 avait un passage remis par
`restoreDropped` dans 68 dictées (section « Passages remis » de cleanup-2.md), dont une trentaine de vraies
pertes de sens : listes à éléments parallèles prises pour des répétitions, « non » qui nie pris pour une
correction, sigles en majuscules pris pour « du », mots isolés perdus, deux montants dits à la suite dont il
gardait le premier.

## Ce qui a changé

1. **Corpus de pièges** (`training/cleanup-3/corpus/`, 710 textes propres, ~90 % en français, écrits selon
   `../cleanup-2/CONVENTIONS.md`) : listes parallèles (150, « un onglet pour les factures, un onglet pour les
   devis »), « non » qui nie et oppositions à deux valeurs (150, « les commandes non expédiées », « c'est pas le
   prix qui bloque, c'est le délai »), sigles qui ressemblent à un mot outil (150, « le retour du BE », « le DU »,
   « le CA », MCP, CRM, ERP), mots courts ou rares et paires de montants (150, « ban », « le plus », noms de
   famille, « 12 € pour l'adulte, 8 € pour l'enfant »), et 110 monologues qui mêlent au moins trois pièges.
   Les formulations des vraies dictées citées dans cleanup-2.md en sont exclues.
2. **Bruit** (`gen_c3.py`, sur la base de `gen3.py`) : les virgules entre éléments d'une liste tombent moins
   souvent ; les textes avec un « non » qui nie reçoivent plus souvent une vraie correction orale ailleurs, pour
   que le modèle distingue les deux sans oublier les corrections (l'écueil de la passe v4) ; deux montants ou
   heures dits à la suite sans marqueur (« 300 €, 200 € par mois ») gardent les deux valeurs dans la cible.
3. **Données alignées sur `restoreDropped`** : toute paire dont la cible supprime un mot que `restore.py`
   remettrait est écartée, dans les nouvelles données comme dans celles de Cleanup 2 rejouées. C'était le cas
   de 7 % des données de Cleanup 2 (faux départs avec un mot inventé, nombres) : le modèle apprenait des
   suppressions que l'app annule ensuite en recollant le passage dicté, ce qui donne une sortie moins propre
   que s'il avait gardé le passage. Mélange final : 4 054 nouveaux exemples, 6 081 exemples de Cleanup 2.
4. **Entraînement** (`train-c3.yaml`) : 600 itérations, affinage complet, à partir de Cleanup 2. L'atelier
   de Cleanup 2 (poids MLX) avait disparu : `gguf_to_hf.py` déquantifie le fichier publié (Q8_0, et Q6_K pour
   `ffn_down`). Reconverti en Q6_K, il donne exactement les mêmes sorties que l'original (30 sur 30 comparées),
   à la même vitesse. Perte de validation 0,022 → 0,017 (point 400) → 0,016 (point 600, retenu).

## Résultats (2 décembre 2026, M4, 16 Go)

Tout vient de l'app (`Ramage --cleanuptest … --dump`, Q6_K, décodage spéculatif, réparation, passages remis,
garde-fou et replis compris), chiffré par `training/cleanup-3/score.py`. WER = taux d'erreur par mot sur
l'ensemble du banc, plus bas c'est mieux ; « contenu » ignore ponctuation et majuscules.

**Les 452 vraies dictées** (sans référence) :

| | Dictées avec un passage remis | Replis sur les règles |
|---|---|---|
| Cleanup 2 | 69 | 8 |
| **Cleanup 3** | **47** | 9 |

(68 dans cleanup-2.md : une dictée de plus d'un passage à l'autre, à cause des délais.) 37 des 69 dictées ne
sont plus remises. 15 dictées sont remises par Cleanup 3 et ne l'étaient pas par Cleanup 2 : la moitié sont des
tics que le modèle a raison de retirer (« en gros », « en effet », « justement ») et que `restoreDropped` remet
par excès ; les autres sont de vraies pertes, rattrapées par `restoreDropped` (un « 07 » dans un numéro de
téléphone, « custom », une opposition « galien X, alors qu'il s'agit de Y », un long passage après une reprise
« dans la dans l'arborescence »).

**Les cas types du ticket**, sortie du modèle avant `restoreDropped` :

| Dicté | Cleanup 2 | Cleanup 3 |
|---|---|---|
| une couleur pour manquant, une couleur pour bloquant | une couleur pour bloquer | une couleur pour manquant, une couleur pour bloquant |
| des MCP non officiels | des officiels | des MCP non officiels |
| quel est le vrai DU actuel | quel est le vrai. Actuel. | quel est le vrai DU actuel |
| qu'on se fasse ban adresse mail | qu'on se fasse adresse mail | qu'on se fasse ban adresse mail |
| elle paye 300 euros 200€ par mois | elle paye 300 € par mois | elle paye 300 €, 200 € par mois |
| on s'en fout de classer dans Miba, ce qu'on veut c'est classer dans Septeo | on s'en fout de classer dans Septeo | (identique à la dictée) |
| Tu appuies sur le plus sur WhatsApp | Tu appuies sur WhatsApp | Tu appuies sur WhatsApp (toujours perdu) |
| pour Marc Brua Isabelle Veil | pour Marc, Isabelle, Veil | pour Marc, Isabelle, Veil (toujours perdu) |

**130 vraies dictées avec références écrites à la main** (banc privé hors du dépôt : les 68 dictées remises
par Cleanup 2 et 62 tirées au hasard) :

| | Identiques | WER | WER contenu | Passages remis | Replis |
|---|---|---|---|---|---|
| Cleanup 2 | 29 | 0,104 | 0,050 | 67 | 3 |
| **Cleanup 3** | 29 | **0,097** | **0,046** | **32** | 4 |

**Bancs synthétiques** :

| | Dictées réalistes (`eval.jsonl`, 50) | Pièges (71, jamais vus) | Corrections orales (55, jamais vues) |
|---|---|---|---|
| | identiques / WER / remis | identiques / WER / remis | appliquées : app / modèle seul |
| Cleanup 2 | 28 / 0,055 / 2 | 37 / 0,019 / 11 | 49 / 51 |
| **Cleanup 3** | 27 / 0,056 / 1 | **52** / **0,010** / **5** | 50 / 51 |

Le banc des pièges est la part tenue à l'écart du nouveau corpus (17 listes, 16 négations, 14 mots ou chiffres,
13 monologues, 11 sigles). Le banc des corrections prend les références d'`eval.jsonl` et des pièges et y
injecte une correction orale (« tu peux prévenir Emily, non, je me trompe, Axel ? ») : le modèle doit retirer
la mauvaise valeur et garder la bonne. Il les applique aussi bien qu'avant : la passe n'a pas l'écueil de la v4.

Sur `eval.jsonl`, le seul recul qui compte : « avant vendredi ? Enfin, avant jeudi, plutôt » garde les deux
dates, comme Cleanup 1 avec les corrections déjà ponctuées par Parakeet. Le reste des écarts va dans les deux
sens (une virgule, un « ? », « Donc » gardé, « version 2 »).

**Latence** : inchangée. Trois passages alternés sur les 130 vraies dictées : médiane 0,198 s pour Cleanup 2,
0,192 s pour Cleanup 3, rapport apparié 1,00 (et 0,99 pour Cleanup 2 reconverti). Un premier passage isolé
donnait +13 % : c'était le bruit d'un passage à l'autre (~10 %), pas le modèle.

**Garde-fou** : `Ramage --guardtest` et `restore.py` donnent le même texte sur les 695 sorties de Cleanup 3
(5 rejets du garde-fou).

## Limites connues

- **Mots isolés rares** : « le plus » (le bouton) et un nom de famille (« Brua ») sont toujours perdus.
  `restoreDropped` les remet.
- **Oppositions** : réglé dans le cas de Miba et Septeo, mais une opposition semblable (« galien X, alors qu'il
  s'agit de Y ») est encore prise pour une correction.
- **Tics remis par excès** : une partie des 47 dictées remises sont des « en gros », « en effet », « je crois »
  retirés à raison. C'est `restoreDropped` qu'il faut affiner (une liste de tics plus longue), pas le modèle.
- **Deux valeurs sans marqueur** : le modèle garde les deux (« 300 €, 200 € par mois »). C'est voulu : rien ne
  dit laquelle est la bonne, et `restoreDropped` remettrait celle qu'il supprimerait.
- Les limites de Cleanup 2 tiennent toujours (fragments très courts, minutes des heures corrigées, mots mal
  reconnus par Parakeet, corrections déjà ponctuées).

## Fichiers

- `training/cleanup-3/` : corpus, `gen_c3.py` (bruit), `train-c3.yaml`, `gguf_to_hf.py` (GGUF publié → poids
  MLX), `export.sh` (point de sauvegarde → GGUF Q6_K, llama.cpp b12728), `bench.sh` et `score.py` (mesure dans
  l'app).
- Atelier `~/murmure-cleanup` (hors du dépôt) : `base/cleanup2-bf16`, `data-c3/`, `runs/full-c3/` (point 600),
  `gguf/murmure-cleanup-3.gguf`, `bench-real/` (banc privé : `all452.jsonl`, `real.jsonl` avec références,
  `corrections.jsonl`), `results/`.
- Reproduire, depuis `~/murmure-cleanup` :
  ```
  PYTHONPATH=dl/llama/src/gguf-py venv/bin/python gguf_to_hf.py murmure-cleanup-2.gguf base/qwen05-cfg base/cleanup2
  venv/bin/python -m mlx_lm convert --hf-path base/cleanup2 --mlx-path base/cleanup2-bf16 --dtype bfloat16
  venv/bin/python cleanup-1/gen.py cleanup-1/corpus data-v2
  venv/bin/python cleanup-2/gen3.py cleanup-2/corpus cleanup-1/corpus data-v2 data-v3
  venv/bin/python cleanup-3/gen_c3.py cleanup-3/corpus cleanup-2/corpus cleanup-1/corpus data-v3 data-c3
  venv/bin/python -m mlx_lm lora -c train-c3.yaml
  training/cleanup-3/export.sh runs/full-c3 0000600
  training/cleanup-3/bench.sh gguf/full-c3-0000600-q6k.gguf c3-600
  ```
  (chemins des scripts relatifs à `training/` du dépôt.) Les mesures ont été faites avec un binaire compilé
  avec `restoreDropped` et `--dump`. Compilation locale sans Xcode : `SDKROOT=…/MacOSX26.sdk`, comme
  `Scripts/build-app.sh`.

## Pistes

- Affiner `restoreDropped` sur les tics (« en gros », « en effet », « je crois », « justement ») : une bonne
  part des remis restants viendraient à disparaître sans toucher au modèle.
- Une passe courte sur les oppositions (« X, alors qu'il s'agit de Y ») et les numéros de téléphone longs.
