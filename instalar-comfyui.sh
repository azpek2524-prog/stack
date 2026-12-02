#!/usr/bin/env bash
# =============================================================================
# instalar-comfyui.sh v1 — ComfyUI + stack de imágenes NSFW (Krea 2)
# Para RunPod GPU 48GB. Se puede ejecutar solo o lo llama instalar-stack-llm.sh
# cuando STACK=comfy.
#
# Instala:
#   - ComfyUI + torch cu128 + nodos personalizados (Krea2, rgthree, Easy-Use,
#     Impact Pack/Subpack)
#   - Modelo bigLove KreaLife 1 (Krea 2, ~25.6 GB) desde Civitai
#   - Text encoder qwen3vl 4B fp8 y VAE qwen_image (HF público)
#   - LoRA smartphone slider (Civitai) + upscaler 4x-UltraSharp (HF público)
#   - Workflows de imagen (texto->imagen, edición y upscale+face detailer)
#
# Requiere CIVITAI_API_KEY para el checkpoint y el LoRA. Si no está en el
# entorno, se pide por terminal. SKIP_CIVITAI=1 instala solo el código (pruebas).
#
# Uso:  STACK=comfy bash instalar-comfyui.sh
#       curl -fsSL <url>/instalar-comfyui.sh | bash
# =============================================================================
set -euo pipefail

BASE_URL="${STACK_BASE_URL:-https://huggingface.co/Crisdxdxxd/stack-amigo/resolve/main}"
COMFY="/root/apps/ComfyUI"
MODELS="$COMFY/models"
CN="$COMFY/custom_nodes"
WORKFLOWS="$COMFY/user/default/workflows"
CIVITAI_API_KEY="${CIVITAI_API_KEY:-}"
SKIP_CIVITAI="${SKIP_CIVITAI:-0}"
BIGLOVE_SIZE=25640200560

log()  { echo "[comfy $(date +%H:%M:%S)] $*"; }
warn() { echo "[comfy $(date +%H:%M:%S)] AVISO: $*" >&2; }
die()  { echo "[comfy $(date +%H:%M:%S)] ERROR: $*" >&2; exit 1; }

echo "=================================================================="
echo " Instalador de ComfyUI + imágenes NSFW (Krea 2)"
echo "=================================================================="

command -v nvidia-smi >/dev/null || die "No hay GPU/nvidia-smi."
GPU_MB=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits | head -1)
[ "${GPU_MB:-0}" -ge 40000 ] || die "Hacen falta 40GB+ de VRAM (tienes ${GPU_MB} MiB)."

AVAIL_GB=$(df -BG --output=avail /root | tail -1 | tr -dc '0-9')
NEED_GB=55
[ -x "$COMFY/venv/bin/python" ] && NEED_GB=$((NEED_GB - 10))
[ -s "$MODELS/diffusion_models/bigLove_krealife1.safetensors" ] && NEED_GB=$((NEED_GB - 25))
[ "$NEED_GB" -lt 8 ] && NEED_GB=8
log "Disco libre: ${AVAIL_GB}GB (necesarios ~${NEED_GB}GB en este paso)"
[ "${AVAIL_GB:-0}" -ge "$NEED_GB" ] || die "Disco insuficiente. Usa container disk de 150GB."

# --- 0. Dependencias base ----------------------------------------------------
command -v git >/dev/null || apt-get install -y -q git
command -v curl >/dev/null || apt-get install -y -q curl
command -v uv >/dev/null || pip install -q --break-system-packages uv 2>/dev/null \
    || curl -fsSL https://astral.sh/uv/install.sh | sh
export PATH="$HOME/.local/bin:$PATH"; hash -r
command -v uv >/dev/null || die "uv no está disponible."

# --- 1. Código de ComfyUI ---------------------------------------------------
if [ ! -f "$COMFY/requirements.txt" ]; then
    log "Descargando ComfyUI..."
    mkdir -p "$COMFY"
    curl -fsSL "https://codeload.github.com/comfyanonymous/ComfyUI/tar.gz/refs/heads/master" -o /tmp/comfy.tgz
    mkdir -p /tmp/cx
    tar xzf /tmp/comfy.tgz -C /tmp/cx --strip-components=1
    cp -a /tmp/cx/. "$COMFY"/
    rm -rf /tmp/cx /tmp/comfy.tgz
else
    log "ComfyUI ya descargado."
fi
mkdir -p "$MODELS"/{diffusion_models,text_encoders,vae,loras,upscale_models,ultralytics/bbox,checkpoints} "$WORKFLOWS"

# --- 2. Entorno Python + torch cu128 ---------------------------------------
if [ ! -x "$COMFY/venv/bin/python" ]; then
    log "Creando venv de ComfyUI (Python 3.12)..."
    uv venv "$COMFY/venv" --python 3.12
fi
if ! "$COMFY/venv/bin/python" -c "import torch; assert torch.cuda.is_available()" 2>/dev/null; then
    log "Instalando torch 2.8.0 cu128 (compatible con drivers CUDA 12.8/13.x)..."
    uv pip install --python "$COMFY/venv/bin/python" \
        torch==2.8.0 torchvision==0.23.0 torchaudio==2.8.0 \
        --index-url https://download.pytorch.org/whl/cu128
fi
if [ -f "$COMFY/requirements.txt" ]; then
    log "Instalando dependencias de ComfyUI..."
    UV_CACHE_DIR=/tmp/uvcache uv pip install --python "$COMFY/venv/bin/python" -r "$COMFY/requirements.txt"
fi

# --- 3. Nodos personalizados -------------------------------------------------
log "Instalando nodos personalizados..."
clone() { [ -d "$2" ] || git clone -q --depth 1 "$1" "$2"; }
clone "https://github.com/huwhitememes/comfyui-krea2-conditioning.git" "$CN/comfyui-krea2-conditioning" &
clone "https://github.com/lbouaraba/comfyui-krea2edit.git" "$CN/comfyui-krea2edit" &
clone "https://github.com/yolain/ComfyUI-Easy-Use.git" "$CN/ComfyUI-Easy-Use" &
clone "https://github.com/ltdrdata/ComfyUI-Impact-Pack.git" "$CN/ComfyUI-Impact-Pack" &
clone "https://github.com/ltdrdata/ComfyUI-Impact-Subpack.git" "$CN/ComfyUI-Impact-Subpack" &
wait
for d in "$CN"/*/; do
    [ -f "$d/requirements.txt" ] && UV_CACHE_DIR=/tmp/uvcache uv pip install -q --python "$COMFY/venv/bin/python" -r "$d/requirements.txt" 2>/dev/null || true
done
UV_CACHE_DIR=/tmp/uvcache uv pip install -q --python "$COMFY/venv/bin/python" opencv-python-headless 2>/dev/null || true

# --- 4. Descargas ------------------------------------------------------------
verificar_safetensors() {
    python3 - "$1" <<'PY' 2>/dev/null
import json, sys, os
f = sys.argv[1]; size = os.path.getsize(f)
h = open(f, 'rb'); ln = int.from_bytes(h.read(8), 'little')
hd = json.loads(h.read(ln))
ends = [v['data_offsets'][1] for v in hd.values()
        if isinstance(v, dict) and 'data_offsets' in v]
sys.exit(0 if ends and size == 8 + ln + max(ends) else 1)
PY
}

descargar_rangos() { # url destino partes [header]
    local url="$1" out="$2" n="${3:-16}" hdr="${4:-}"
    local total ch parts i s e exp got hdrs=() pids=()
    [ -n "$hdr" ] && hdrs=(-H "$hdr")
    total=$(curl -fsIL "${hdrs[@]}" "$url" 2>/dev/null | grep -i '^content-length' | tail -1 | tr -d '\r' | awk '{print $2}')
    [ -n "$total" ] || return 1
    [ "$total" -gt 1000000 ] || return 1
    parts=$(mktemp -d); ch=$(( (total + n - 1) / n ))
    for i in $(seq 0 $((n-1))); do
        s=$((i*ch)); e=$((s+ch-1)); [ "$e" -ge "$total" ] && e=$((total-1))
        ( for a in 1 2 3 4; do
            curl -fsL --retry 3 -r "${s}-${e}" "${hdrs[@]}" "$url" -o "$parts/p$i" && break
            sleep 2
          done ) & pids+=($!)
    done
    wait "${pids[@]}"
    for i in $(seq 0 $((n-1))); do
        s=$((i*ch)); e=$((s+ch-1)); [ "$e" -ge "$total" ] && e=$((total-1))
        exp=$((e-s+1)); got=$(stat -c%s "$parts/p$i" 2>/dev/null || echo 0)
        [ "$got" = "$exp" ] || { rm -rf "$parts"; return 1; }
    done
    ls "$parts"/p* | sort -V | xargs cat > "$out"
    rm -rf "$parts"
    [ "$(stat -c%s "$out")" = "$total" ] || return 1
}

descargar() { # url destino [expected_size] [header]
    local url="$1" out="$2" expected="${3:-0}" hdr="${4:-}"
    local cur args=()
    [ -n "$hdr" ] && args=(-H "$hdr")
    cur=$(stat -c%s "$out" 2>/dev/null || echo 0)
    if [ "$expected" != "0" ] && [ "$cur" = "$expected" ]; then
        echo "  OK ya completo: $(basename "$out")"; return 0
    fi
    if [ "$cur" -gt 1000000 ] && { [ "$expected" = "0" ] || [ "$cur" = "$expected" ]; }; then
        if [[ "$out" != *.pth && "$out" != *.pt ]]; then
            verificar_safetensors "$out" && { echo "  OK ya completo: $(basename "$out")"; return 0; }
        else
            echo "  OK ya completo: $(basename "$out")"; return 0
        fi
    fi
    echo "  Descargando $(basename "$out")..."
    mkdir -p "$(dirname "$out")"
    if ! descargar_rangos "$url" "$out" 16 "$hdr"; then
        warn "Rangos fallaron; fallback a descarga simple."
        rm -f "$out"
        if ! curl -fL --retry 3 "${args[@]}" "$url" -o "$out"; then
            rm -f "$out"; return 1
        fi
    fi
    if [[ "$out" == *.safetensors ]]; then
        verificar_safetensors "$out" || { rm -f "$out"; die "Archivo corrupto: $out"; }
    fi
    [ "$(stat -c%s "$out")" -gt 1000000 ] || { rm -f "$out"; die "Descarga vacía: $out"; }
    echo "  OK $(basename "$out") ($(stat -c%s "$out") bytes)"
}

HF="https://huggingface.co"
descargar "$HF/Comfy-Org/Krea-2/resolve/main/text_encoders/qwen3vl_4b_fp8_scaled.safetensors" \
    "$MODELS/text_encoders/qwen3vl_4b_fp8_scaled.safetensors" 0 "" || die "No pude bajar el text encoder."
descargar "$HF/Comfy-Org/Krea-2/resolve/main/vae/qwen_image_vae.safetensors" \
    "$MODELS/vae/qwen_image_vae.safetensors" 0 "" || die "No pude bajar el VAE."
descargar "$HF/lokCX/4x-Ultrasharp/resolve/main/4x-UltraSharp.pth" \
    "$MODELS/upscale_models/4x-UltraSharp.pth" 0 "" || true
descargar "$HF/Bingsu/adetailer/resolve/main/face_yolov9c.pt" \
    "$MODELS/ultralytics/bbox/face_yolov9c.pt" 0 "" || true
# LoRAs de edicion (HF publico, conradlocke/krea2-identity-edit)
descargar "$HF/conradlocke/krea2-identity-edit/resolve/main/krea2_identity_edit_v2.safetensors" \
    "$MODELS/loras/krea2_identity_edit_v2.safetensors" 0 "" || warn "No pude bajar el LoRA Identity Edit v2."
descargar "$HF/conradlocke/krea2-identity-edit/resolve/main/krea2_general_edit_v2.safetensors" \
    "$MODELS/loras/krea2_general_edit_v2.safetensors" 0 "" || warn "No pude bajar el LoRA General Edit v2."

if [ "$SKIP_CIVITAI" = "1" ]; then
    warn "SKIP_CIVITAI=1 -> no bajo checkpoint ni LoRA de Civitai (modo prueba)."
    # Sin Civitai no hay bigLove; usamos Krea-2 Turbo fp8 oficial (HF publico, sin
    # token). Es el modelo con el que quedan apuntados los workflows mas abajo.
    log "Bajando Krea-2 Turbo fp8 oficial desde HF (~13 GB)..."
    descargar "$HF/Comfy-Org/Krea-2/resolve/main/diffusion_models/krea2_turbo_fp8_scaled.safetensors" \
        "$MODELS/diffusion_models/krea2_turbo_fp8_scaled.safetensors" 0 "" \
        || warn "No pude bajar krea2_turbo_fp8_scaled.safetensors; los workflows quedaran sin modelo."
else
    if [ -z "$CIVITAI_API_KEY" ]; then
        printf '%s\n' "API key de Civitai para el checkpoint bigLove (25,6 GB)." \
            "Dejala VACIA y pulsa Enter para usar el modelo Turbo publico" \
            "(Krea-2 Turbo fp8, 13 GB, descarga de HF sin cuenta)."
        if read -rsp "API key de Civitai [Enter = sin key]: " CIVITAI_API_KEY </dev/tty; then
            echo
        else
            CIVITAI_API_KEY=""
        fi
    fi
    # Sin key -> camino publico, sin cuentas de ningun tipo.
    [ -n "$CIVITAI_API_KEY" ] || SKIP_CIVITAI=1
    if [ "$SKIP_CIVITAI" = "1" ]; then
        warn "Sin key de Civitai: instalo Krea-2 Turbo fp8 (publico, 13 GB)."
        log "Bajando Krea-2 Turbo fp8 oficial desde HF..."
        descargar "$HF/Comfy-Org/Krea-2/resolve/main/diffusion_models/krea2_turbo_fp8_scaled.safetensors" \
            "$MODELS/diffusion_models/krea2_turbo_fp8_scaled.safetensors" 0 "" \
            || warn "No pude bajar krea2_turbo_fp8_scaled.safetensors; los workflows quedaran sin modelo."
    else
        AUTH="Authorization: Bearer $CIVITAI_API_KEY"
        log "Descargando checkpoint bigLove KreaLife 1 (~25.6 GB) desde Civitai..."
        # 3153561 / fileId 3034867 = bigLove_krealife1.safetensors
        CIV_URL="https://civitai.com/api/download/models/3153561?fileId=3034867&token=$CIVITAI_API_KEY"
        descargar "$CIV_URL" "$MODELS/diffusion_models/bigLove_krealife1.safetensors" "$BIGLOVE_SIZE" "$AUTH" \
            || die "No pude bajar bigLove de Civitai (¿key caducada o modelo retirado?)."
        log "Descargando LoRA smartphone slider (Civitai)..."
        descargar "https://civitai.com/api/download/models/3151907?token=$CIVITAI_API_KEY" \
            "$MODELS/loras/krea-smartphone-photo-slider.safetensors" 0 "$AUTH" || warn "LoRA smartphone falló; el workflow funcionará sin él."
    fi
fi

# --- 5. Workflows ------------------------------------------------------------
log "Instalando workflows..."
for f in krea2_biglove_t2i.json KreaEdit.json krea2_biglove_upscale_fd.json; do
    if curl -fsSL "$BASE_URL/workflows/$f" -o "$WORKFLOWS/$f"; then
        echo "  $f"
    else
        warn "No pude descargar el workflow $f"
    fi
done
if curl -fsSL "$BASE_URL/workflows/ejemplo.png" -o "$COMFY/input/ejemplo.png"; then
    echo "  ejemplo.png (imagen de entrada para KreaEdit)"
fi

# Herramientas de mantenimiento (se bajan del kit: el script puede venir por curl|bash)
mkdir -p /root/scripts
for f in adaptar_workflows.py graph2api.py comfyui_up.sh; do
    curl -fsSL "$BASE_URL/$f" -o "/root/scripts/$f" && chmod +x "/root/scripts/$f" \
        || warn "No pude descargar $f"
done

# Reapuntar los workflows a lo que realmente se instalo (bigLove o Krea-2 Turbo)
# y desactivar LoRAs ausentes: si no, al arrastrarlos al canvas fallan.
if [ -f /root/scripts/adaptar_workflows.py ]; then
    python3 /root/scripts/adaptar_workflows.py "$WORKFLOWS" "$MODELS" || warn "No pude adaptar los workflows."
fi

# --- 6. Arrancar y verificar -------------------------------------------------
if ! curl -s --max-time 3 http://localhost:8188/system_stats >/dev/null; then
    log "Arrancando ComfyUI en :8188..."
    cd "$COMFY"
    setsid nohup "$COMFY/venv/bin/python" main.py --listen 0.0.0.0 --port 8188 > /root/logs_comfyui.log 2>&1 &
    disown 2>/dev/null || true
    for i in $(seq 1 60); do
        curl -s --max-time 2 http://localhost:8188/system_stats >/dev/null && break
        sleep 2
    done
fi
curl -s --max-time 3 http://localhost:8188/system_stats >/dev/null \
    || die "ComfyUI no responde en :8188. Mira /root/logs_comfyui.log"

log "Comprobando que los nodos del workflow existen..."
python3 - <<'PY' || true
import json, urllib.request
info = json.load(urllib.request.urlopen("http://localhost:8188/object_info", timeout=30))
need = ["UNETLoader","CLIPLoader","VAELoader","LoraLoader","LoraLoaderModelOnly","CLIPTextEncode",
        "EmptyLatentImage","EmptySD3LatentImage","KSampler","VAEDecode","VAEEncode","SaveImage","LoadImage",
        "Krea2EditModelPatch","Krea2EditGroundedEncode","ResolutionSelector",
        "ResizeImageMaskNode","UpscaleModelLoader","ImageUpscaleWithModel",
        "UltralyticsDetectorProvider","FaceDetailer"]
missing = [n for n in need if n not in info]
print("  nodos OK" if not missing else "  FALTAN: " + ", ".join(missing))
PY

cat <<EOF

==================================================================
 ComfyUI LISTO
------------------------------------------------------------------
  ComfyUI (:8188):  $(curl -s -o /dev/null -w '%{http_code}' http://localhost:8188/ 2>/dev/null || echo '?')
  Workflows:        $WORKFLOWS
    - krea2_biglove_t2i.json        (texto -> imagen)
    - KreaEdit.json                 (imagen -> imagen; usa input/ejemplo.png)
    - krea2_biglove_upscale_fd.json (upscale 4x + FaceDetailer)
EOF
if [ -n "${RUNPOD_POD_ID:-}" ]; then
    echo "  URL pública:      https://${RUNPOD_POD_ID}-8188.proxy.runpod.net/"
fi
cat <<'EOF'
------------------------------------------------------------------
  IMPORTANTE (GPU de 48GB): el LLM y ComfyUI NO caben a la vez.
  Antes de generar imágenes, libera la VRAM del LLM:
      ollama stop qwen3.8-27b-uncensored
  Y antes de volver a chatear, libera ComfyUI desde su menú
  ("Free model and node cache") o reinicia el pod.
==================================================================
EOF
