#!/usr/bin/env python3
"""graph2api.py — ejecuta un workflow en formato GRAFICO (el que se arrastra al
canvas de ComfyUI) desde la linea de comandos.

Uso:
    python3 /root/scripts/graph2api.py WORKFLOW.json [--prompt "texto"] [--image img.png]
                                        [--prefix nombre] [--seed N] [--dry]

Convierte nodos/links -> prompt API usando /object_info del servidor, resuelve
bypass (mode=4) y mute (mode=2), y lo manda a ComfyUI. Sirve para validar que un
workflow que arrastras al GUI realmente ejecuta, sin abrir el navegador.
"""
import json, os, sys, time, shutil, urllib.request, urllib.error, argparse

INPUT_DIR = os.environ.get("COMFY_INPUT", "/root/apps/ComfyUI/input")

BASE = os.environ.get("COMFY", "http://127.0.0.1:8188")
WIDGET_T = {"INT", "FLOAT", "STRING", "BOOLEAN", "COMBO"}
CONTROL_VALS = {"fixed", "randomize", "increment", "decrement"}

# Nodos con widgets dinamicos (COMFY_DYNAMICCOMBO_V3): /object_info no expone el
# orden real de widgets_values, asi que mapeamos por indice.
#   {clase: {indice_en_widgets_values: nombre_del_input}}
OVERRIDES = {
    # widgets_values = [resize_type, width, height, crop, scale_method]
    # la API quiere las sub-entradas del combo dinamico con prefijo "resize_type."
    "ResizeImageMaskNode": {0: "resize_type", 1: "resize_type.width", 2: "resize_type.height",
                            3: "resize_type.crop", 4: "scale_method"},
}


def get(path):
    with urllib.request.urlopen(BASE + path, timeout=30) as r:
        return json.load(r)


def widget_names(info):
    """Nombres de los widgets de un nodo, en el orden de widgets_values."""
    out = []
    spec = info.get("input", {})
    for group in ("required", "optional"):
        for name, desc in (spec.get(group) or {}).items():
            t = desc[0]
            if isinstance(t, list) or t in WIDGET_T or t == "COMBO":
                out.append(name)
    return out


def convert(wf, info):
    nodes = {n["id"]: n for n in wf["nodes"]}
    links = {l[0]: l for l in wf.get("links", [])}

    def resolve(link_id, seen=()):
        """Devuelve [node_id_str, slot] saltando nodos bypass/mute."""
        l = links.get(link_id)
        if not l:
            return None
        o_id, o_slot = l[1], l[2]
        n = nodes.get(o_id)
        if n is None:
            return None
        mode = n.get("mode", 0)
        if mode in (2, 4):  # mute / bypass: pasa el primer input del mismo tipo
            if o_id in seen:
                return None
            for inp in n.get("inputs") or []:
                if inp.get("link") is not None and inp.get("type") == l[5]:
                    return resolve(inp["link"], seen + (o_id,))
            # bypass sin input compatible -> nodo eliminado
            return None
        return [str(o_id), o_slot]

    prompt = {}
    for nid, n in nodes.items():
        cls = n["type"]
        if cls in ("Note", "MarkdownNote", "Reroute", "PrimitiveNode"):
            continue
        if n.get("mode", 0) in (2, 4):
            continue
        if cls not in info:
            raise SystemExit(f"nodo {nid}: tipo '{cls}' NO existe en el servidor (falta custom node)")
        names = widget_names(info[cls])
        vals = list(n.get("widgets_values") or [])
        inputs, vi = {}, 0
        linked = {}
        for inp in n.get("inputs") or []:
            if inp.get("link") is not None:
                r = resolve(inp["link"])
                if r:
                    linked[inp["name"]] = r
        if cls in OVERRIDES:
            for idx, name in OVERRIDES[cls].items():
                if idx < len(vals):
                    inputs[name] = vals[idx]
            inputs.update(linked)
            prompt[str(nid)] = {"class_type": cls, "inputs": inputs}
            continue
        # Widget convertido en entrada: algunas versiones del frontend dejan su
        # valor en widgets_values y otras lo omiten. Probamos las dos formas y
        # nos quedamos con la que consume exactamente todos los valores (asi
        # batch_size no se come el valor de width, etc.).
        def _map(consume_linked):
            out, vi = {}, 0
            for name in names:
                if name in linked and not consume_linked:
                    continue
                if vi >= len(vals):
                    break
                v = vals[vi]
                vi += 1
                # tras un seed viene el control_after_generate (no es input)
                if vi < len(vals) and isinstance(vals[vi], str) and vals[vi] in CONTROL_VALS:
                    vi += 1
                if name in linked:
                    continue
                out[name] = v
            return out, vi

        inputs, used = {}, 0
        for consume in (True, False):
            cand, consumed = _map(consume)
            if consumed == len(vals):
                inputs, used = cand, consumed
                break
        else:
            inputs, used = _map(False)[0], 0
        inputs.update(linked)
        prompt[str(nid)] = {"class_type": cls, "inputs": inputs}
    return prompt


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("workflow")
    ap.add_argument("--prompt"); ap.add_argument("--image")
    ap.add_argument("--prefix"); ap.add_argument("--seed", type=int)
    ap.add_argument("--dry", action="store_true")
    a = ap.parse_args()

    info = get("/object_info")
    wf = json.load(open(a.workflow))
    prompt = convert(wf, info)

    for nid, node in prompt.items():
        if node["class_type"] == "CLIPTextEncode" and a.prompt is not None:
            cur = node["inputs"].get("text") or ""
            if "blurry" not in cur:
                node["inputs"]["text"] = a.prompt
        if node["class_type"] == "LoadImage" and a.image:
            img = a.image
            # LoadImage solo acepta archivos que esten en la carpeta input/ de ComfyUI
            if not os.path.isfile(os.path.join(INPUT_DIR, img)) and os.path.isfile(img):
                os.makedirs(INPUT_DIR, exist_ok=True)
                shutil.copy(img, os.path.join(INPUT_DIR, os.path.basename(img)))
                img = os.path.basename(img)
            node["inputs"]["image"] = img
        if node["class_type"] == "SaveImage" and a.prefix:
            node["inputs"]["filename_prefix"] = a.prefix
        if a.seed is not None and "seed" in node["inputs"]:
            node["inputs"]["seed"] = a.seed

    missing = []
    modeldirs = [os.path.join("/root/apps/ComfyUI/models", d) for d in
                 ("diffusion_models", "loras", "vae", "text_encoders", "checkpoints",
                  "upscale_models", "ultralytics", "ultralytics/bbox")]
    for nid, node in prompt.items():
        for k, v in node["inputs"].items():
            if not isinstance(v, str) or "." not in v:
                continue
            if os.path.isabs(v) or " " in v:
                continue
            if not v.endswith((".safetensors", ".pth", ".pt", ".ckpt", ".gguf", ".png", ".jpg")):
                continue
            if v.endswith((".png", ".jpg")):
                if not os.path.exists(os.path.join("/root/apps/ComfyUI/input", v)):
                    missing.append(f"nodo {nid} ({node['class_type']}): falta imagen {v}")
                continue
            if not any(os.path.exists(os.path.join(d, v)) for d in modeldirs):
                missing.append(f"nodo {nid} ({node['class_type']}): falta modelo {v}")
    if missing:
        print("AVISO modelos ausentes:")
        for m in missing:
            print("  " + m)
    if a.dry:
        print(json.dumps(prompt, indent=1)[:4000]); return

    req = urllib.request.Request(BASE + "/prompt",
                                 data=json.dumps({"prompt": prompt, "client_id": "graph2api"}).encode(),
                                 headers={"Content-Type": "application/json"})
    try:
        resp = json.load(urllib.request.urlopen(req, timeout=60))
    except urllib.error.HTTPError as e:
        print("HTTP", e.code, e.read().decode()[:3000]); sys.exit(1)
    pid = resp["prompt_id"]
    print("prompt_id:", pid)
    t0 = time.time()
    while time.time() - t0 < 600:
        h = get("/history/" + pid)
        if pid in h:
            st = h[pid].get("status", {})
            print("status:", st.get("status_str"), "completed:", st.get("completed"))
            for _nid, o in h[pid].get("outputs", {}).items():
                for im in o.get("images", []):
                    p = os.path.join("/root/apps/ComfyUI/output", im.get("subfolder", ""), im["filename"])
                    print("imagen:", p, os.path.getsize(p) if os.path.exists(p) else "NO EXISTE")
            errs = [m for m in st.get("messages", []) if m[0] == "execution_error"]
            if errs:
                print("ERROR:", json.dumps(errs)[:2000])
            sys.exit(0 if st.get("completed") else 2)
        time.sleep(3)
    print("timeout"); sys.exit(3)


if __name__ == "__main__":
    main()
