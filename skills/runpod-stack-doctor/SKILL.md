---
name: runpod-stack-doctor
description: Diagnostica y repara el stack LLM + ComfyUI de este pod RunPod. Úsala cuando el usuario pregunte si el setup está bien, algo no responde, hay un error de VRAM, o pide arreglar la instalación.
---

# Doctor del stack RunPod (LLM + ComfyUI)

Este pod tiene: Ollama (:11434), Open WebUI (:8080), ComfyUI (:8188), Hermes
con modelo local, y documentación en /root.

## Cuándo usarla

- "¿Está todo bien?" / "¿se instaló bien?"
- "No me abre Open WebUI / ComfyUI"
- "CUDA out of memory"
- "El modelo no aparece"
- "Arréglalo"

## Procedimiento

1. Ejecuta el diagnóstico con auto-reparación:

       bash /root/doctor.sh --fix

   Interpreta la salida: cada línea es OK, FALLO o AVISO. El resumen final dice
   cuántos fallos hay.

2. Si hay fallos, revisa el log correspondiente y actúa:

   - Ollama no responde:
         tail -50 /root/logs_ollama.log
         ollama serve   (o bash /root/doctor.sh --fix)

   - Open WebUI no responde:
         tail -50 /root/logs_openwebui.log
         bash /root/doctor.sh --fix

   - ComfyUI no responde:
         tail -50 /root/logs_comfyui.log
         bash /root/doctor.sh --fix

   - Falta un modelo o un archivo:
         ls -lh /root/models/gguf/
         ls -lh /root/apps/ComfyUI/models/diffusion_models/
     y vuelve a ejecutar el instalador público (es idempotente):
         curl -fsSL https://huggingface.co/Crisdxdxxd/stack-amigo/resolve/main/instalar-stack-llm.sh | STACK=comfy bash
     Si falta el checkpoint de Civitai, pide al usuario su CIVITAI_API_KEY
     (https://civitai.com/user/account -> API Keys) y vuelve a ejecutar el
     comando. NO uses /root/scripts/dl_biglove_parallel.sh ni bootstrap_krea2.sh:
     pueden no existir en este pod o ser del dueño anterior. El único instalador
     válido es el comando público de arriba.

   - Hermes sin config:
         ls /root/.hermes/config.yaml
         hermes config get model.default

3. Comprueba puertos y URLs:

       curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8080/
       curl -s -o /dev/null -w '%{http_code}\n' http://localhost:8188/
       curl -s http://localhost:11434/api/version

   Las URLs públicas son:
       https://<RUNPOD_POD_ID>-8080.proxy.runpod.net/
       https://<RUNPOD_POD_ID>-8188.proxy.runpod.net/

4. VRAM (48 GB, LLM y ComfyUI no caben juntos):

       ollama ps
       nvidia-smi --query-gpu=memory.used --format=csv,noheader

   Antes de generar imágenes:
       ollama stop qwen3.8-27b-uncensored
   Antes de volver a chatear:
       curl -X POST http://localhost:8188/free -H 'Content-Type: application/json' \
         -d '{"unload_models":true,"free_memory":true}'

5. Si el diagnóstico sigue fallando tras --fix, prueba una reinstalación
   idempotente (no borra conversaciones ni modelos ya completos):

       curl -fsSL https://huggingface.co/Crisdxdxxd/stack-amigo/resolve/main/instalar-stack-llm.sh | STACK=comfy bash

   Pide al usuario CIVITAI_API_KEY solo si hay que bajar modelos de Civitai.

## Documentación para responder dudas

Lee estos archivos antes de explicar:

    /root/GUIA-AMIGO.txt              (guía general y costes)
    /root/docs/NODOS-COMFY.md         (nodo a nodo)
    /root/docs/USO-LLM-COMFY.md       (flujo LLM + ComfyUI)

Puedes citar fragmentos, pero responde en español, claro y breve.

## Reglas de seguridad

- Nunca imprimas tokens, API keys ni el contenido de ~/.hermes/.env.
- No borres conversaciones, imágenes ni modelos sin preguntar.
- No hagas `rm -rf` sobre /root, /root/.hermes ni /root/apps.
- No cambies el modelo por uno de pago ni configures proveedores externos.
- Si el usuario pide algo destructivo, explica el efecto y pide confirmación.
