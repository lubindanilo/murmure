#!/bin/zsh
# Fusionne un point de sauvegarde MLX (affinage complet) et le convertit en GGUF Q6_K, la quantification publiée.
#   training/cleanup-3/export.sh runs/full-c3 0000400      -> gguf/full-c3-0000400-q6k.gguf
#   training/cleanup-3/export.sh base/cleanup2-bf16         -> gguf/cleanup2-bf16-q6k.gguf (modèle MLX déjà fusionné)
# Dossier de travail : ~/murmure-cleanup (venv, llama.cpp b12728 dans dl/llama, la version de l'app).
set -e
cd ~/murmure-cleanup
run=$1; step=$2
mkdir -p gguf
if [ -n "$step" ]; then
  name=$(basename $run)-$step
  tmp=ck/$name; mkdir -p $tmp
  cp $run/adapter_config.json $tmp/
  cp $run/${step}_adapters.safetensors $tmp/adapters.safetensors
  ./venv/bin/python -m mlx_lm fuse --model base/cleanup2-bf16 --adapter-path $tmp --save-path fused/$name > /dev/null
  src=fused/$name
else
  name=$(basename $run); src=$run; tmp=""
fi
PYTHONPATH=dl/llama/src/gguf-py ./venv/bin/python dl/llama/src/convert_hf_to_gguf.py $src --outtype f16 --outfile gguf/$name-f16.gguf > /dev/null 2>&1
dl/llama/bin/llama-b12728/llama-quantize gguf/$name-f16.gguf gguf/$name-q6k.gguf Q6_K > /dev/null 2>&1
rm -f gguf/$name-f16.gguf
[ -n "$tmp" ] && rm -rf $tmp fused/$name
ls -la gguf/$name-q6k.gguf
