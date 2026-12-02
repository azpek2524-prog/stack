#!/usr/bin/env python3
"""adaptar_workflows.py — deja los workflows del kit apuntando a lo que hay
REALMENTE instalado en el pod.

Motivo: los workflows del kit apuntan a bigLove (Civitai) y a LoRAs que solo se
descargan con API key de Civitai. En modo prueba se instala Krea-2 Turbo fp8
oficial, asi que hay que reapuntar el UNETLoader y desactivar (bypass) los LoRAs
que no existen; si no, al arrastrar el workflow al canvas falla.

Uso:  python3 adaptar_workflows.py <dir_workflows> <dir_models>
"""
import json
import os
import re
import sys

CANDIDATOS_UNET = ["bigLove_krealife1.safetensors", "krea2_turbo_fp8_scaled.safetensors"]
LORA_TYPES = {"LoraLoader", "LoraLoaderModelOnly", "LoraLoaderModelOnlyAdvanced"}


def buscar(nombre, subdirs):
    for d in subdirs:
        if os.path.exists(os.path.join(d, nombre)):
            return True
    return False


def main():
    wdir = sys.argv[1] if len(sys.argv) > 1 else "/root/apps/ComfyUI/user/default/workflows"
    mdir = sys.argv[2] if len(sys.argv) > 2 else "/root/apps/ComfyUI/models"
    dirs = {k: os.path.join(mdir, k) for k in
            ("diffusion_models", "loras", "checkpoints", "vae", "text_encoders", "upscale_models")}

    unet = next((u for u in CANDIDATOS_UNET if buscar(u, [dirs["diffusion_models"], dirs["checkpoints"]])), None)
    if not unet:
        print("AVISO: no hay modelo de difusion instalado; workflows sin tocar.")
        return 0
    print(f"modelo detectado: {unet}")

    for f in sorted(os.listdir(wdir)):
        if not f.endswith(".json"):
            continue
        path = os.path.join(wdir, f)
        try:
            d = json.load(open(path))
        except Exception as e:
            print(f"  {f}: no es JSON ({e})")
            continue
        cambios, bypass, avisos = [], [], []
        for n in d.get("nodes", []):
            t = n.get("type")
            w = n.get("widgets_values")
            if t in ("UNETLoader", "CheckpointLoaderSimple") and isinstance(w, list) and w:
                actual = w[0]
                if actual == unet:
                    continue
                tiene = buscar(actual, [dirs["diffusion_models"], dirs["checkpoints"]])
                if tiene:
                    continue  # el modelo existe: no tocar nada
                # Solo sustituimos modelos de la familia Krea2; un modelo de video
                # (MiniMax H3) o cualquier otro NO se toca.
                if not re.search(r"(biglove|krea)", actual, re.I):
                    avisos.append(f"falta {actual} (no lo sustituyo)")
                    continue
                cambios.append(f"{t}: {actual} -> {unet}")
                w[0] = unet
            elif t in LORA_TYPES and isinstance(w, list) and w:
                if not buscar(w[0], [dirs["loras"]]) and n.get("mode") != 4:
                    n["mode"] = 4
                    bypass.append(w[0])
        if cambios or bypass:
            json.dump(d, open(path, "w"), ensure_ascii=False)
            print(f"  {f}: " + "; ".join(cambios + [f"bypass LoRA {x}" for x in bypass]))
        for a in avisos:
            print(f"  {f}: AVISO {a}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
