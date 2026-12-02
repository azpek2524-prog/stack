# stack-amigo — chat + imágenes NSFW en RunPod (GPU 48 GB)

Kit de instalación para montar en un pod RunPod (A40 / A6000 / L40S de 48 GB):

- **Ollama** con Qwen3.8 27B Q8_0 (chat sin filtros) + variante rápida.
- **Open WebUI** en el puerto 8080 (interfaz de chat).
- **ComfyUI** en el puerto 8188 con Krea 2 / bigLove KreaLife 1 y workflows de
  texto→imagen, edición y upscale + FaceDetailer.
- **Hermes Agent** configurado con el modelo local, con dos skills:
  `runpod-stack-doctor` (diagnostica y repara) y `krea2-prompt` (convierte ideas
  en prompts para Krea 2).
- **doctor.sh**: comprobación y auto-reparación de todo el stack.

## Requisitos

- RunPod GPU 48 GB (A40/A6000/L40S).
- Container disk 150 GB.
- Puertos HTTP expuestos al crear el pod: **8080,8188**.
- Cuenta gratuita en Civitai + API key (solo para descargar el checkpoint).
- ~25-40 minutos la primera vez.

## Instalación rápida

En el terminal web del pod:

```bash
curl -fsSL https://huggingface.co/Crisdxdxxd/stack-amigo/resolve/main/instalar-stack-llm.sh | STACK=comfy bash
```

Te pedirá la API key de Civitai (entrada oculta). Al terminar te da las URLs:

- `https://<pod-id>-8080.proxy.runpod.net/` — chat
- `https://<pod-id>-8188.proxy.runpod.net/` — imágenes

El primer usuario que se registre en Open WebUI queda como administrador.

## Contenido

| Archivo | Para qué |
|---|---|
| `instalar-stack-llm.sh` | Instalador principal (LLM + Open WebUI + Hermes + doctor). Con `STACK=comfy` llama al de ComfyUI. |
| `instalar-comfyui.sh` | ComfyUI + modelos + workflows. Idempotente. |
| `doctor.sh` | Diagnóstico y auto-reparación (`--fix`, `--test-llm`). |
| `GUIA-AMIGO.txt` | Guía completa para principiantes. |
| `docs/NODOS-COMFY.md` | Explicación nodo a nodo de los workflows. |
| `docs/USO-LLM-COMFY.md` | Cómo usar el LLM y ComfyUI juntos en 48 GB. |
| `workflows/` | Plantillas de ComfyUI (t2i, edición, upscale). |
| `skills/` | Skills de Hermes (`runpod-stack-doctor`, `krea2-prompt`). |

## Seguridad

- No hay tokens ni claves en este repo. La API key de Civitai se pide en
  tiempo de instalación y no se guarda.
- Los modelos se descargan de Hugging Face (público) y Civitai (con la key del
  usuario).
- El contenido es NSFW y sin filtros: úsalo bajo tu responsabilidad.
- La URL del pod es pública con un ID difícil de adivinar; registra el primer
  usuario como admin inmediatamente.

## Verificar

```bash
bash /root/doctor.sh --fix
hermes    # pregunta: "revisa el setup"
```
