#!/usr/bin/env bash
# =============================================================================
# doctor.sh — diagnóstico y auto-reparación del stack LLM + ComfyUI (RunPod A40)
#
# Uso:
#   bash /root/doctor.sh            # solo diagnostica
#   bash /root/doctor.sh --fix      # además arranca servicios caídos
#   bash /root/doctor.sh --test-llm # prueba una generación corta (carga el LLM)
#
# Salida: líneas "OK / FALLO / AVISO" y un resumen final. Exit 0 si todo OK.
# =============================================================================
set -uo pipefail

FIX=0; TEST_LLM=0
for a in "$@"; do
    case "$a" in
        --fix) FIX=1 ;;
        --test-llm) TEST_LLM=1 ;;
        -h|--help) sed -n '2,12p' "$0"; exit 0 ;;
    esac
done

OK=0; FAIL=0; WARN=0
ok()   { echo "OK    $*"; OK=$((OK+1)); }
fail() { echo "FALLO $*"; FAIL=$((FAIL+1)); }
warn() { echo "AVISO $*"; WARN=$((WARN+1)); }

echo "=================================================================="
echo " Diagnóstico del stack — $(date '+%Y-%m-%d %H:%M:%S')"
echo "=================================================================="

# --- GPU ---------------------------------------------------------------------
if command -v nvidia-smi >/dev/null; then
    GNAME=$(nvidia-smi --query-gpu=name --format=csv,noheader | head -1)
    GTOTAL=$(nvidia-smi --query-gpu=memory.total --format=csv,noheader,nounits | head -1)
    GUSED=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits | head -1)
    GFREE=$(( ${GTOTAL:-0} - ${GUSED:-0} ))
    ok "GPU: ${GNAME:-?} (${GUSED:-?} MiB usados, ${GFREE} MiB libres de ${GTOTAL:-?})"
else
    fail "nvidia-smi no existe: el pod no tiene GPU."
fi

# --- Disco -------------------------------------------------------------------
AVAIL=$(df -BG --output=avail /root | tail -1 | tr -dc '0-9')
if [ "${AVAIL:-0}" -ge 10 ]; then ok "Disco libre en /root: ${AVAIL}GB"; else fail "Disco casi lleno: ${AVAIL}GB"; fi

# --- Ollama ------------------------------------------------------------------
if ! command -v ollama >/dev/null; then
    fail "Ollama no está instalado (ejecuta el instalador: STACK=llm)."
else
    if ! curl -s --max-time 2 http://localhost:11434/api/version >/dev/null; then
        if [ "$FIX" = "1" ]; then
            echo "      -> arrancando Ollama..."
            OLLAMA_MODELS=/root/apps/ollama-models OLLAMA_HOST=0.0.0.0:11434 \
                setsid nohup ollama serve > /root/logs_ollama.log 2>&1 &
            for i in $(seq 1 30); do curl -s --max-time 2 http://localhost:11434/api/version >/dev/null && break; sleep 1; done
        fi
    fi
    if curl -s --max-time 2 http://localhost:11434/api/version >/dev/null; then
        ok "Ollama responde: $(curl -s http://localhost:11434/api/version)"
        MODELS=$(ollama list 2>/dev/null | awk 'NR>1{print $1}')
        echo "$MODELS" | grep -q '^qwen3.8-27b-uncensored' && ok "modelo qwen3.8-27b-uncensored presente" || fail "falta qwen3.8-27b-uncensored"
        echo "$MODELS" | grep -q '^qwen3-fast' && ok "modelo qwen3-fast presente" || warn "falta qwen3-fast"
        PS=$(ollama ps 2>/dev/null)
        if echo "$PS" | grep -q '100% GPU'; then
            ok "modelo cargado 100% GPU"
        elif echo "$PS" | grep -q 'CPU'; then
            fail "modelo cargado en CPU (no cabe en VRAM)"
        fi
    else
        fail "Ollama no responde en :11434 (mira /root/logs_ollama.log)"
    fi
fi

# --- Open WebUI --------------------------------------------------------------
CODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://localhost:8080/ 2>/dev/null || echo 000)
if [ "$CODE" = "200" ]; then
    ok "Open WebUI responde en :8080"
elif [ -x /root/apps/open-webui-venv/bin/open-webui ]; then
    if [ "$FIX" = "1" ]; then
        echo "      -> arrancando Open WebUI..."
        cd /root/apps
        HF_HOME=/root/.cache/huggingface OLLAMA_BASE_URL=http://localhost:11434 \
        WEBUI_AUTH=true DATA_DIR=/root/apps/open-webui-data \
            setsid nohup /root/apps/open-webui-venv/bin/open-webui serve --port 8080 \
            >> /root/logs_openwebui.log 2>&1 &
        for i in $(seq 1 30); do
            code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 2 http://localhost:8080/ 2>/dev/null || echo 000)
            [ "$code" = "200" ] && break; sleep 2
        done
        code=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://localhost:8080/ 2>/dev/null || echo 000)
        [ "$code" = "200" ] && ok "Open WebUI arrancado en :8080" || fail "Open WebUI sigue sin responder (mira /root/logs_openwebui.log)"
    else
        fail "Open WebUI instalado pero no responde (usa --fix o mira /root/logs_openwebui.log)"
    fi
else
    warn "Open WebUI no instalado (normal si solo querías ComfyUI)."
fi

# --- ComfyUI -----------------------------------------------------------------
CCODE=$(curl -s -o /dev/null -w '%{http_code}' --max-time 3 http://localhost:8188/ 2>/dev/null || echo 000)
if [ "$CCODE" = "200" ]; then
    ok "ComfyUI responde en :8188"
elif [ -x /root/apps/ComfyUI/venv/bin/python ] && [ -f /root/apps/ComfyUI/main.py ]; then
    if [ "$FIX" = "1" ]; then
        echo "      -> arrancando ComfyUI..."
        cd /root/apps/ComfyUI
        setsid nohup ./venv/bin/python main.py --listen 0.0.0.0 --port 8188 > /root/logs_comfyui.log 2>&1 &
        for i in $(seq 1 60); do
            curl -s --max-time 2 http://localhost:8188/system_stats >/dev/null && break; sleep 2
        done
        curl -s --max-time 3 http://localhost:8188/system_stats >/dev/null \
            && ok "ComfyUI arrancado en :8188" || fail "ComfyUI sigue sin responder (mira /root/logs_comfyui.log)"
    else
        fail "ComfyUI instalado pero no responde (usa --fix o mira /root/logs_comfyui.log)"
    fi
else
    warn "ComfyUI no instalado (normal con STACK=llm)."
fi

# --- Archivos de modelos -----------------------------------------------------
check_file() { # ruta tamaño_minimo descripción
    if [ -s "$1" ]; then
        SZ=$(stat -c%s "$1")
        if [ "$SZ" -ge "$2" ]; then ok "$3 ($(numfmt --to=iec "$SZ" 2>/dev/null || echo "$SZ"))"; else fail "$3 incompleto ($SZ bytes)"; fi
    else
        fail "$3 no existe: $1"
    fi
}
GGUF=/root/models/gguf/Huihui-Qwen3.8-27B-abliterated-Q8_0.gguf
check_file "$GGUF" 29000000000 "GGUF del LLM"
if [ -d /root/apps/ComfyUI ]; then
  for f in \
    "/root/apps/ComfyUI/models/diffusion_models/krea2_turbo_fp8_scaled.safetensors:12000000000:checkpoint krea2 Turbo (el del kit)" \
    "/root/apps/ComfyUI/models/text_encoders/qwen3vl_4b_fp8_scaled.safetensors:4000000000:text encoder qwen3vl 4B" \
    "/root/apps/ComfyUI/models/vae/qwen_image_vae.safetensors:200000000:VAE qwen_image"; do
      IFS=: read -r ruta min desc <<< "$f"
      check_file "$ruta" "$min" "$desc"
  done
  # bigLove sale de Civitai y necesita API key: si no esta, no es un fallo del pod
  if [ -s "/root/apps/ComfyUI/models/diffusion_models/bigLove_krealife1.safetensors" ]; then
      ok "checkpoint bigLove KreaLife (de Civitai)"
  else
      warn "bigLove KreaLife no esta: es OPCIONAL (solo se baja con API key de Civitai). El kit va con krea2 Turbo."
  fi
else
  warn "ComfyUI no instalado: no compruebo modelos de imagen."
fi

# --- Hermes ------------------------------------------------------------------
if command -v hermes >/dev/null; then
    if [ -f /root/.hermes/config.yaml ]; then
        MODELO=$(hermes config get model.default 2>/dev/null | tail -1)
        if [ "$MODELO" = "qwen3.8-27b-uncensored:latest" ] || [ "$MODELO" = "qwen3.8-27b-uncensored" ]; then
            ok "Hermes configurado con el modelo local ($MODELO)"
        else
            warn "Hermes apunta a otro modelo: '$MODELO' (pon qwen3.8-27b-uncensored:latest)"
        fi
        CTX=$(hermes config get model.context_length 2>/dev/null | tail -1)
        [ "${CTX:-0}" -ge 64000 ] 2>/dev/null && ok "Hermes context_length=$CTX" || fail "Hermes context_length=$CTX (debe ser >=64000)"
    else
        fail "Hermes instalado pero sin configuración (~/.hermes/config.yaml)"
    fi
    if [ -d /root/.hermes/skills/runpod-stack-doctor ]; then ok "skill runpod-stack-doctor instalada"; else warn "falta la skill runpod-stack-doctor"; fi
    if [ -d /root/.hermes/skills/krea2-prompt ]; then ok "skill krea2-prompt instalada"; else warn "falta la skill krea2-prompt"; fi
else
    fail "Hermes no está instalado."
fi

# --- Prueba opcional del LLM -------------------------------------------------
if [ "$TEST_LLM" = "1" ]; then
    echo "      -> probando generación (carga el modelo en VRAM)..."
    R=$(curl -s --max-time 180 http://localhost:11434/api/generate \
        -d '{"model":"qwen3-fast","prompt":"Responde solo: OK","stream":false,"options":{"num_predict":8}}')
    if echo "$R" | grep -q '"response"'; then ok "prueba de generación del LLM correcta"; else fail "el LLM no generó respuesta"; fi
fi

# --- VRAM / convivencia ------------------------------------------------------
if command -v nvidia-smi >/dev/null; then
    USED=$(nvidia-smi --query-gpu=memory.used --format=csv,noheader,nounits | head -1)
    if [ "${USED:-0}" -gt 40000 ]; then
        warn "VRAM usada ${USED} MiB: LLM y ComfyUI no caben a la vez en 48GB."
        warn "Libera uno: ollama stop qwen3.8-27b-uncensored  |  ComfyUI -> Free model and node cache"
    fi
fi

echo "------------------------------------------------------------------"
echo " RESUMEN: $OK OK, $FAIL fallos, $WARN avisos"
if [ "$FAIL" -gt 0 ]; then
    echo " Sugerencia: vuelve a ejecutar el instalador con STACK=comfy (es idempotente)."
    echo " Logs: /root/logs_instalacion.txt /root/logs_ollama.log /root/logs_openwebui.log /root/logs_comfyui.log"
    exit 1
fi
echo " Todo correcto."
exit 0
