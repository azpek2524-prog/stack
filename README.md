---
title: stack-amigo
emoji: 🚀
colorFrom: indigo
colorTo: gray
sdk: static
pinned: false
license: mit
---

# stack-amigo — chat + imágenes NSFW en RunPod (GPU 48 GB)

Kit de instalación para montar en un pod RunPod (A40 / A6000 / L40S de 48 GB):

- **Ollama** con Qwen3.8 27B Q8_0 (chat sin filtros) + variante rápida.
- **Open WebUI** en el puerto 8080 (interfaz de chat).
- **ComfyUI** en el puerto 8188 con Krea 2 (Turbo fp8 o bigLove KreaLife 1) y
  workflows de texto→imagen, edición de fotos y upscale + FaceDetailer.
- **Hermes Agent** configurado con el modelo local (sin claves de terceros), con
  dos skills: `runpod-stack-doctor` (diagnostica y repara) y `krea2-prompt`.
- **doctor.sh**: comprobación y auto-reparación de todo el stack.

## El cerebro de Hermes: local u OpenRouter

Por defecto Hermes piensa con el **modelo local** (Qwen3.8 27B en Ollama):
gratis, privado, sin filtros — ideal para refinar prompts NSFW.

Si el amigo quiere un modelo de nube (DeepSeek, Claude…) para preguntas
técnicas, necesita **su propia** cuenta y API key de OpenRouter:

```bash
hermes model     # elige OpenRouter, pega la key y el modelo
# o por comandos:
hermes config set model.provider openrouter
hermes config set model.default deepseek/deepseek-chat
hermes config unset model.base_url
hermes config unset model.api_mode
```

Volver al local: `hermes model` → Ollama, o
`hermes config set model.provider custom:qwen-ollama` +
`hermes config set model.base_url http://127.0.0.1:11434/v1`.
Detalle en `GUIA-AMIGO.txt`, sección 11.

## ¿Una GPU o dos?

En una A40 de 46 GB el chat rápido (`qwen3-fast`, 16k) y ComfyUI Turbo caben
juntos (43,7 GB medidos). Con el modelo de 65k, con upscale, con H3 o con
batches grandes **no** caben: hay que liberar uno.

Si quieres las dos cosas a tope, monta **dos instancias** en RunPod — una con el
LLM y otra con ComfyUI. ComfyUI se queda con toda su VRAM y el chat nunca se
descarga; a cambio pagas dos GPUs. Puertos, URLs del proxy y cómo apuntar Hermes
y Open WebUI al otro pod: apartado «DOS PODS EN VEZ DE UNO» de `GUIA-AMIGO.txt`.

## Requisitos

- RunPod GPU 48 GB (A40/A6000/L40S).
- Container disk 150 GB (mínimo real ~100 GB).
- Puertos HTTP expuestos **al crear** el pod: **8080,8188**.
- ~25-40 minutos la primera vez.

**Claves: ninguna obligatoria.** Todo el software y el modelo de imágenes por
defecto (Krea 2 Turbo fp8, 13 GB) se descargan de Hugging Face público. No hace
falta cuenta de HF ni de OpenRouter.

Opcional: una API key gratuita de Civitai si prefieres el checkpoint
bigLove KreaLife 1 (25,6 GB, más fotográfico). Si la dejas vacía, se instala
Turbo.

## Instalación rápida

En el terminal web del pod:

```bash
curl -fsSL https://huggingface.co/Crisdxdxxd/stack-amigo/resolve/main/instalar-stack-llm.sh | STACK=comfy bash
```

Al terminar te da las URLs:

- `https://<pod-id>-8080.proxy.runpod.net/` — chat
- `https://<pod-id>-8188.proxy.runpod.net/` — imágenes

El primer usuario que se registre en Open WebUI queda como administrador:
regístrate antes de compartir la URL.

## Contenido

| Archivo | Para qué |
|---|---|
| `instalar-stack-llm.sh` | Instalador principal (LLM + Open WebUI + Hermes + doctor). Con `STACK=comfy` llama al de ComfyUI. |
| `instalar-comfyui.sh` | ComfyUI + modelos + workflows. Idempotente. |
| `adaptar_workflows.py` | Reapunta los workflows al modelo instalado y desactiva (bypass) los LoRAs que falten. El instalador lo llama solo. |
| `graph2api.py` | Ejecuta un workflow del canvas desde la terminal (para probar sin navegador). |
| `comfyui_up.sh` | Arranca ComfyUI desacoplado del terminal (no muere al cerrar la pestaña). |
| `doctor.sh` | Diagnóstico y auto-reparación (`--fix`, `--test-llm`). |
| `GUIA-AMIGO.txt` | Guía completa para principiantes (español). |
| `docs/NODOS-COMFY.md` | Explicación nodo a nodo de los workflows. |
| `docs/USO-LLM-COMFY.md` | Cómo usar el LLM y ComfyUI juntos en 48 GB. |
| `workflows/` | Plantillas de ComfyUI (t2i, edición, upscale) + ejemplo.png. |
| `skills/` | Skills de Hermes (`runpod-stack-doctor`, `krea2-prompt`). |

## Modelos

| Modelo | Origen | Tamaño | Clave |
|---|---|---|---|
| Krea 2 Turbo fp8 (por defecto) | HF `Comfy-Org/Krea-2` | 13 GB | no |
| bigLove KreaLife 1 (opcional) | Civitai 3153561 | 25,6 GB | API key Civitai |
| qwen3vl 4B text encoder | HF `Comfy-Org/Krea-2` | 5,3 GB | no |
| qwen_image VAE | HF `Comfy-Org/Krea-2` | 0,25 GB | no |
| LoRAs edición (identity/general) | HF `conradlocke/krea2-identity-edit` | ~0,2 GB c/u | no |
| LoRA smartphone slider | Civitai 3151907 | ~0,2 GB | API key Civitai |

## Seguridad

- No hay tokens ni claves en este repo.
- La API key de Civitai, si se usa, se pide en tiempo de instalación y no se
  guarda en el pod (salvo que tú la pongas como variable de entorno).
- El contenido es NSFW y sin filtros: úsalo bajo tu responsabilidad.
- La URL del pod es pública con un ID difícil de adivinar; registra el primer
  usuario como admin inmediatamente.

## Verificar

```bash
bash /root/doctor.sh --fix
hermes    # pregunta: "revisa el setup"
```
