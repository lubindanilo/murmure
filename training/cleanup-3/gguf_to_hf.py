"""Reconstruit des poids Hugging Face (safetensors) à partir d'un GGUF Qwen2 quantifié.

L'atelier de Cleanup 2 (poids MLX en pleine précision) a été perdu ; il ne restait que le fichier publié,
murmure-cleanup-2.gguf (Q8_0 presque partout, Q6_K pour ffn_down). On le déquantifie pour reprendre
l'entraînement à partir de Cleanup 2. L'écart de quantification est de l'ordre de celui du fichier
publié : la troisième passe repart du modèle tel qu'il tourne dans l'app.

    PYTHONPATH=dl/llama/src/gguf-py python gguf_to_hf.py modele.gguf dossier-config-qwen sortie/
"""
import json, shutil, sys
from pathlib import Path

import numpy as np
import gguf
from gguf.quants import dequantize
from safetensors.numpy import save_file

NAMES = {
    "attn_q": "self_attn.q_proj", "attn_k": "self_attn.k_proj", "attn_v": "self_attn.v_proj",
    "attn_output": "self_attn.o_proj", "ffn_gate": "mlp.gate_proj", "ffn_up": "mlp.up_proj",
    "ffn_down": "mlp.down_proj", "attn_norm": "input_layernorm", "ffn_norm": "post_attention_layernorm",
}


def hf_name(name):
    if name == "token_embd.weight":
        return "model.embed_tokens.weight"
    if name == "output_norm.weight":
        return "model.norm.weight"
    if name == "output.weight":
        return "lm_head.weight"
    _, layer, part, kind = name.split(".")
    return f"model.layers.{layer}.{NAMES[part]}.{kind}"


def main():
    src, cfg, out = Path(sys.argv[1]), Path(sys.argv[2]), Path(sys.argv[3])
    reader = gguf.GGUFReader(src)
    tensors = {}
    for t in reader.tensors:
        # GGUF range les dimensions à l'envers (ne0 = colonnes) : la forme numpy est l'inverse.
        arr = dequantize(t.data, t.tensor_type).reshape(tuple(reversed(t.shape.tolist())))
        tensors[hf_name(t.name)] = arr.astype(np.float32)
    # Qwen2.5-0.5B partage l'embedding et la tête de sortie (tie_word_embeddings).
    tensors.pop("lm_head.weight", None)
    out.mkdir(parents=True, exist_ok=True)
    # bfloat16 n'existe pas dans numpy : on garde du float32 (2 Go), MLX le convertit au chargement.
    save_file(tensors, str(out / "model.safetensors"), metadata={"format": "pt"})
    for f in cfg.iterdir():
        if f.is_file() and not f.name.endswith(".safetensors"):
            shutil.copy(f, out / f.name)
    conf = json.loads((out / "config.json").read_text())
    conf["torch_dtype"] = "float32"
    (out / "config.json").write_text(json.dumps(conf, indent=2))
    print(len(tensors), "tenseurs ->", out)


if __name__ == "__main__":
    main()
