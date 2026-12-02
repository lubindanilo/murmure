#!/bin/zsh
# Mesure un modèle GGUF dans l'app (Ramage --cleanuptest : décodage spéculatif, réparation, passages remis,
# garde-fou et replis compris) sur quatre bancs, puis score.py. À lancer GPU libre (pas d'entraînement en même
# temps), sinon la latence et les replis sur délai sont faux.
#   training/cleanup-3/bench.sh gguf/full-c3-0000400-q6k.gguf c3-400 [binaire Ramage]
# Bancs : bench-real/all452.jsonl (vraies dictées, sans référence), bench-real/real.jsonl (130 vraies dictées
# avec références écrites à la main, privé), Tests/cleanup-bench/eval.jsonl (50), data-c3/test.meta.jsonl
# (71 pièges jamais vus à l'entraînement).
set -e
here=${0:A:h}
cd ~/murmure-cleanup
model=${1:A}; name=$2; app=${3:-app/Ramage-c2restore}
mkdir -p results
for b in real452:bench-real/all452.jsonl real:bench-real/real.jsonl eval:$here/../../Tests/cleanup-bench/eval.jsonl pieges:data-c3/test.meta.jsonl; do
  k=${b%%:*}; f=${b#*:}
  $app --cleanuptest $f --cleanup-model $model --dump results/$name-$k.dump.jsonl > results/$name-$k.txt 2>/dev/null || true
  if [ $k = real452 ]; then ref=""; else ref=$f; fi
  printf "%-8s " $k; ./venv/bin/python $here/score.py results/$name-$k.txt $ref
done
