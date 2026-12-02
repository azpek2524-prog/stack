#!/usr/bin/env bash
# =============================================================================
# instalar-stack-llm.sh  v1
# Stack LLM para RunPod GPU 48GB (A40 / A6000 / L40S) — pensado para novatos.
#
# Instala, sin pedir ningún token ni cuenta de Hugging Face:
#   1. Ollama (servidor de modelos, interno :11434)
#   2. Qwen3.8 27B "abliterated" Q8_0 (29 GB, repo público) + variante rápida
#   3. Open WebUI (interfaz de chat, público :8080)
#   4. Hermes Agent (opcional, agente de terminal; queda configurado al modelo local)
#   5. Búsqueda web ddgs (DuckDuckGo) dentro de Open WebUI
#
# Uso normal (en el terminal web del pod):
#   curl -fsSL <URL_DEL_SCRIPT> | bash
#
# Es IDEMPOTENTE: si ya está instalado, lo detecta y no vuelve a descargar nada.
# Todo vive en /root. No usa /workspace ni volúmenes persistentes.
# =============================================================================
set -euo pipefail

MODEL_REPO="huihui-ai/Huihui-Qwen3.8-27B-abliterated-GGUF"
MODEL_FILE="Huihui-Qwen3.8-27B-abliterated-Q8_0.gguf"
MODEL_SIZE=29047084320
MODEL_URL="https://huggingface.co/${MODEL_REPO}/resolve/main/${MODEL_FILE}"
GGUF="/root/models/gguf/${MODEL_FILE}"
STACK="${STACK:-llm}"
BASE_URL="${STACK_BASE_URL:-https://huggingface.co/Crisdxdxxd/stack-amigo/resolve/main}"
case "$STACK" in llm|comfy) ;; *) echo "STACK inválido: $STACK (usa llm|comfy)" >&2; exit 1;; esac

mkdir -p /root/logs /root/apps /root/models/gguf
LOG="/root/logs_instalacion.txt"
exec > >(tee -a "$LOG") 2>&1

log()  { echo "[instalador $(date +%H:%M:%S)] $*"; }
warn() { echo "[instalador $(date +%H:%M:%S)] AVISO: $*" >&2; }
die()  { echo "[instalador $(date +%H:%M:%S)] ERROR: $*" >&2; exit 1; }

echo "=================================================================="
echo " Instalador del stack — modo: $STACK"
echo "=================================================================="

# --- 0. Comprobaciones previas ------------------------------------------------
command -v nvidia-smi >/dev/null || die "No hay nvidia-smi: este pod no tiene GPU."
GPU_NAME=$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)
GPU_MB=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits | head -1)
log "GPU detectada: $GPU_NAME (${GPU_MB} MiB)"
if [ "${GPU_MB:-0}" -lt 40000 ]; then
    die "Hacen falta ~40GB+ de VRAM para el modelo Q8_0 (tienes ${GPU_MB} MiB).
     Usa una GPU A40, A6000 o L40S de 48GB."
fi

AVAIL_GB=$(df -BG --output=avail /root | tail -1 | tr -dc '0-9')
# Espacio necesario, descontando lo que ya esté instalado (para poder repetir).
NEED_GB=70
[ "$(stat -c%s "$GGUF" 2>/dev/null || echo 0)" = "$MODEL_SIZE" ] && NEED_GB=$((NEED_GB - 30))
command -v ollama >/dev/null && ollama list 2>/dev/null | grep -q '^qwen3.8-27b-uncensored' && NEED_GB=$((NEED_GB - 30))
[ -x /root/apps/open-webui-venv/bin/open-webui ] && NEED_GB=$((NEED_GB - 8))
[ "$NEED_GB" -lt 5 ] && NEED_GB=5
log "Disco libre en /root: ${AVAIL_GB}GB (se necesitan ~${NEED_GB}GB en este paso)"
[ "${AVAIL_GB:-0}" -ge "$NEED_GB" ] || die "Disco insuficiente (${AVAIL_GB}GB libres, hacen falta ~${NEED_GB}GB). Recrea el pod con 'container disk' de 120GB."

# --- 0b. Paquetes base --------------------------------------------------------
if ! command -v zstd >/dev/null || ! command -v lspci >/dev/null; then
    log "Instalando zstd + pciutils..."
    export DEBIAN_FRONTEND=noninteractive
    apt-get update -qq || warn "apt-get update falló; intento instalar igual"
    apt-get install -y -q zstd pciutils || die "No pude instalar zstd/pciutils."
fi

# --- 1. Ollama ----------------------------------------------------------------
if ! command -v ollama >/dev/null; then
    log "Instalando Ollama..."
    curl -fsSL https://ollama.com/install.sh | sh
fi
if ! curl -s --max-time 2 http://localhost:11434/api/version >/dev/null; then
    log "Arrancando Ollama en 0.0.0.0:11434..."
    OLLAMA_MODELS=/root/apps/ollama-models OLLAMA_HOST=0.0.0.0:11434 \
        setsid nohup ollama serve > /root/logs_ollama.log 2>&1 &
        disown 2>/dev/null || true
    for i in $(seq 1 30); do
        curl -s --max-time 2 http://localhost:11434/api/version >/dev/null && break
        sleep 1
    done
fi
curl -s --max-time 3 http://localhost:11434/api/version >/dev/null \
    || die "Ollama no responde en :11434. Mira /root/logs_ollama.log"
log "Ollama OK: $(curl -s http://localhost:11434/api/version)"

# --- 2. Descargar el modelo GGUF (repo público, sin token) --------------------
descargar_por_rangos() {
    # $1=URL $2=destino $3=n_partes
    local url="$1" out="$2" n="${3:-16}"
    local total ch parts i s e exp got pids=()
    total=$(curl -fsIL "$url" 2>/dev/null | grep -i '^content-length' | tail -1 | tr -d '\r' | awk '{print $2}')
    [ -n "$total" ] || return 1
    [ "$total" -gt 1000000 ] || return 1
    parts=$(mktemp -d)
    ch=$(( (total + n - 1) / n ))
    for i in $(seq 0 $((n-1))); do
        s=$((i*ch)); e=$((s+ch-1)); [ "$e" -ge "$total" ] && e=$((total-1))
        ( for a in 1 2 3 4 5 6; do
            curl -fsL --retry 3 -r "${s}-${e}" "$url" -o "$parts/p$i" && break
            sleep 2
          done ) & pids+=($!)
    done
    wait "${pids[@]}"
    for i in $(seq 0 $((n-1))); do
        s=$((i*ch)); e=$((s+ch-1)); [ "$e" -ge "$total" ] && e=$((total-1))
        exp=$((e-s+1)); got=$(stat -c%s "$parts/p$i" 2>/dev/null || echo 0)
        if [ "$got" != "$exp" ]; then
            warn "Descarga por partes incompleta (parte $i: $got/$exp)"
            rm -rf "$parts"; return 1
        fi
    done
    ls "$parts"/p* | sort -V | xargs cat > "$out"
    rm -rf "$parts"
    [ "$(stat -c%s "$out")" = "$total" ] || return 1
    return 0
}

CUR=$(stat -c%s "$GGUF" 2>/dev/null || echo 0)
if [ "$CUR" = "$MODEL_SIZE" ]; then
    log "Modelo ya descargado y completo -> salto la descarga."
else
    log "Descargando el modelo Q8_0 (29 GB)... esto es lo que más tarda."
    if ! descargar_por_rangos "$MODEL_URL" "$GGUF" 16; then
        warn "Descarga multi-conexión falló; uso hf download (más lento)."
        command -v hf >/dev/null || pip install -q --break-system-packages "huggingface_hub[cli]" \
            || pip install -q "huggingface_hub[cli]"
        rm -f "$GGUF"
        hf download "$MODEL_REPO" "$MODEL_FILE" --local-dir /root/models/gguf --max-workers 8
    fi
fi
GGUF_SIZE=$(stat -c%s "$GGUF" 2>/dev/null || echo 0)
[ "$GGUF_SIZE" = "$MODEL_SIZE" ] || die "El modelo quedó incompleto ($GGUF_SIZE de $MODEL_SIZE bytes)."
log "Modelo OK: $GGUF ($GGUF_SIZE bytes)"

# --- 3. Crear los modelos en Ollama ------------------------------------------
# Variante de calidad: contexto 65.536 (Hermes necesita >=64k para usar herramientas)
if ! ollama list | grep -q '^qwen3.8-27b-uncensored'; then
    log "Creando qwen3.8-27b-uncensored (contexto 65536)..."
    printf 'FROM %s\n\nPARAMETER temperature 0.7\nPARAMETER top_p 0.8\nPARAMETER top_k 20\nPARAMETER repeat_penalty 1.05\nPARAMETER num_ctx 65536\n\nSYSTEM """You are a helpful assistant."""\n' "$GGUF" > /root/models/Modelfile
    ollama create qwen3.8-27b-uncensored -f /root/models/Modelfile
fi
# Variante rápida: contexto 16.384, para respuestas cortas
if ! ollama list | grep -q '^qwen3-fast'; then
    log "Creando qwen3-fast (contexto 16384)..."
    printf 'FROM %s\n\nPARAMETER temperature 0.7\nPARAMETER top_p 0.8\nPARAMETER repeat_penalty 1.05\nPARAMETER num_ctx 16384\n' "$GGUF" > /root/models/Modelfile.fast
    ollama create qwen3-fast -f /root/models/Modelfile.fast
fi
log "Modelos de Ollama listos:"
ollama list | sed 's/^/    /'

# --- 4. Open WebUI (interfaz de chat) ----------------------------------------
if [ ! -x /root/apps/open-webui-venv/bin/open-webui ]; then
    log "Instalando Open WebUI (venv; puede tardar unos minutos)..."
    command -v uv >/dev/null || pip install -q --break-system-packages uv 2>/dev/null \
        || curl -fsSL https://astral.sh/uv/install.sh | sh
    export PATH="$HOME/.local/bin:$PATH"; hash -r
    command -v uv >/dev/null || die "uv no quedó instalado; no puedo crear el entorno de Open WebUI."
    uv venv /root/apps/open-webui-venv --python 3.12
    UV_CACHE_DIR=/tmp/uvcache uv pip install --no-cache --python /root/apps/open-webui-venv/bin/python open-webui ddgs
fi
mkdir -p /root/apps/open-webui-data /root/.cache/huggingface
if ! curl -s --max-time 3 http://localhost:8080/ >/dev/null; then
    log "Arrancando Open WebUI en :8080..."
    cd /root/apps
    HF_HOME=/root/.cache/huggingface OLLAMA_BASE_URL=http://localhost:11434 \
    WEBUI_AUTH=true DATA_DIR=/root/apps/open-webui-data \
        setsid nohup /root/apps/open-webui-venv/bin/open-webui serve --port 8080 \
        > /root/logs_openwebui.log 2>&1 &
        disown 2>/dev/null || true
fi

# Búsqueda web: la configuración vive en la base de datos de Open WebUI.
DB=/root/apps/open-webui-data/webui.db
for i in $(seq 1 24); do [ -f "$DB" ] && break; sleep 5; done
if [ -f "$DB" ]; then
    python3 - "$DB" <<'PY' && NEED_RESTART=1 || true
import sqlite3, sys
c = sqlite3.connect(sys.argv[1]); cur = c.cursor()
changed = False
for k, v in (('web.search.enable', 'true'), ('web.search.engine', '"ddgs"')):
    cur.execute("SELECT value FROM config WHERE key=?", (k,))
    if cur.fetchone() != (v,):
        cur.execute("UPDATE config SET value=? WHERE key=?", (v, k))
        if cur.rowcount == 0:
            cur.execute("INSERT INTO config(key,value) VALUES(?,?)", (k, v))
        changed = True
c.commit(); c.close()
sys.exit(0 if changed else 1)
PY
    if [ "${NEED_RESTART:-0}" = "1" ]; then
        log "Activando búsqueda web ddgs (reinicio de Open WebUI)..."
        pkill -f "open-webui-venv/bin/open-webui" 2>/dev/null || true
        sleep 4
        cd /root/apps
        HF_HOME=/root/.cache/huggingface OLLAMA_BASE_URL=http://localhost:11434 \
        WEBUI_AUTH=true DATA_DIR=/root/apps/open-webui-data \
            setsid nohup /root/apps/open-webui-venv/bin/open-webui serve --port 8080 \
            >> /root/logs_openwebui.log 2>&1 &
            disown 2>/dev/null || true
    fi
fi

# --- 5. Hermes Agent (opcional pero incluido) --------------------------------
if ! command -v hermes >/dev/null; then
    log "Instalando Hermes Agent (pip)..."
    pip install -q --break-system-packages hermes-agent 2>/dev/null \
        || pip install -q hermes-agent 2>/dev/null || true
    export PATH="$HOME/.local/bin:$PATH"; hash -r
fi
if command -v hermes >/dev/null; then
    if [ ! -f /root/.hermes/config.yaml ]; then
        log "Configurando Hermes para usar el modelo local (sin API keys)..."
        mkdir -p /root/.hermes
        cat > /root/.hermes/config.yaml <<'YAML'
model:
  default: qwen3.8-27b-uncensored:latest
  provider: custom:qwen-ollama
  base_url: http://127.0.0.1:11434/v1
  api_mode: chat_completions
  context_length: 65536
  ollama_num_ctx: 65536
agent:
  max_turns: 150
custom_providers:
  - name: qwen-ollama
    model: qwen3.8-27b-uncensored:latest
    base_url: http://127.0.0.1:11434/v1
    api_mode: openai
    models:
      - qwen3-fast:latest
      - qwen3.8-27b-uncensored:latest
YAML
    else
        log "Hermes ya tiene configuración -> no la toco."
    fi
    log "Hermes listo (se usa escribiendo: hermes)"
else
    warn "Hermes no quedó en PATH; Open WebUI funciona igual."
fi

# --- 5b. Documentación, skills y doctor para Hermes -------------------------
log "Instalando documentación y skills de Hermes..."
mkdir -p /root/docs /root/.hermes/skills/krea2-prompt /root/.hermes/skills/runpod-stack-doctor
for f in GUIA-AMIGO.txt; do
    curl -fsSL "$BASE_URL/$f" -o "/root/$f" 2>/dev/null || warn "No pude bajar $f"
done
for f in NODOS-COMFY.md USO-LLM-COMFY.md; do
    curl -fsSL "$BASE_URL/docs/$f" -o "/root/docs/$f" 2>/dev/null || warn "No pude bajar docs/$f"
done
curl -fsSL "$BASE_URL/doctor.sh" -o /root/doctor.sh 2>/dev/null && chmod +x /root/doctor.sh || warn "No pude bajar doctor.sh"
curl -fsSL "$BASE_URL/skills/krea2-prompt/SKILL.md" -o /root/.hermes/skills/krea2-prompt/SKILL.md 2>/dev/null || warn "No pude bajar la skill krea2-prompt"
curl -fsSL "$BASE_URL/skills/runpod-stack-doctor/SKILL.md" -o /root/.hermes/skills/runpod-stack-doctor/SKILL.md 2>/dev/null || warn "No pude bajar la skill runpod-stack-doctor"

# --- 5c. ComfyUI (opcional, STACK=comfy) ------------------------------------
if [ "$STACK" = "comfy" ]; then
    log "Instalando ComfyUI + modelos de imagen (puede tardar 10-20 min)..."
    curl -fsSL "$BASE_URL/instalar-comfyui.sh" -o /tmp/instalar-comfyui.sh \
        || die "No pude descargar instalar-comfyui.sh"
    STACK_BASE_URL="$BASE_URL" \
    CIVITAI_API_KEY="${CIVITAI_API_KEY:-}" \
    SKIP_CIVITAI="${SKIP_CIVITAI:-0}" \
        bash /tmp/instalar-comfyui.sh || die "Falló la instalación de ComfyUI."
fi

# --- 6. Verificación final ---------------------------------------------------
log "Esperando a que Open WebUI responda..."
for i in $(seq 1 36); do
    curl -s --max-time 2 -o /dev/null http://localhost:8080/ && break
    sleep 5
done

echo
echo "=================================================================="
echo " LISTO"
echo "------------------------------------------------------------------"
curl -s -o /dev/null -w "  Open WebUI (:8080) ....... HTTP %{http_code}\n" http://localhost:8080/ || true
curl -s -o /dev/null -w "  Ollama (:11434) .......... HTTP %{http_code}\n" http://localhost:11434/api/version || true
if [ "$STACK" = "comfy" ]; then
    curl -s -o /dev/null -w "  ComfyUI (:8188) .......... HTTP %{http_code}\n" http://localhost:8188/ || true
fi
ollama list 2>/dev/null | grep -E '^qwen3' | sed 's/^/  modelo: /'
nvidia-smi --query-gpu=name,memory.total,memory.used --format=csv,noheader 2>/dev/null | sed 's/^/  GPU: /'
echo "  Disco libre: $(df -BG --output=avail /root | tail -1 | tr -dc '0-9')GB"
echo "------------------------------------------------------------------"
if [ -n "${RUNPOD_POD_ID:-}" ]; then
    echo "  ABRE ESTO EN TU NAVEGADOR:"
    echo "    https://${RUNPOD_POD_ID}-8080.proxy.runpod.net/"
    [ "$STACK" = "comfy" ] && echo "    https://${RUNPOD_POD_ID}-8188.proxy.runpod.net/  (ComfyUI)"
else
    echo "  Abre en el navegador la URL pública del puerto 8080 de tu pod."
fi
echo
echo "  El PRIMER usuario que se registre será el administrador."
echo "  Modelo recomendado: qwen3.8-27b-uncensored   (calidad)"
echo "  Modelo rápido:      qwen3-fast              (respuestas cortas)"
echo "  Para que el chat use internet: activa el globo de búsqueda web."
echo "  Para comprobar/reparar todo:  bash /root/doctor.sh --fix"
echo "  Dudas del setup: abre 'hermes' y pregunta."
echo "=================================================================="
echo "  Log completo: /root/logs_instalacion.txt"
echo "=================================================================="
