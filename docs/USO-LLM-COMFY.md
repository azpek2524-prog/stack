# Usar el LLM y ComfyUI juntos (en una GPU de 48 GB)

Este pod tiene dos motores:

  1. LLM local (Qwen3.8 27B en Ollama) -> chat en Open WebUI :8080 y Hermes.
  2. ComfyUI + Krea 2 (bigLove) -> imágenes en :8188.

Con el modelo de chat grande (contexto 65k) NO caben los dos en VRAM a la vez.
Con el modelo rapido (`qwen3-fast`, contexto 16k) SI caben, medido en una A40 de
46 GB: 28 GB el chat + 16 GB ComfyUI Turbo = 43,7 GB de pico, y la velocidad no
baja (12,7 s por imagen con el chat cargado vs 12,9 s solo).

Cifras reales medidas con nvidia-smi en A40 46 GB:

  qwen3.8-27b-uncensored (65k ctx) .......... 33 GB   (ya desborda solo: 10% CPU)
  qwen3-fast            (16k ctx) .......... 28 GB
  ComfyUI Krea 2 Turbo (832x1216, 8 pasos) . 16 GB
  ComfyUI upscale 4x + FaceDetailer ....... 29 GB   (+ chat = 45,5 GB, al limite)

Regla: chat rapido + imagenes normales = a la vez. Upscale, FaceDetailer, batch
> 1 o video (H3) = libera el chat antes, o revientas la VRAM. En una GPU de
98 GB cabe todo siempre.

Si necesitas las dos cosas a tope, monta DOS pods de RunPod: uno con el LLM y
otro con ComfyUI. ComfyUI se queda con toda la VRAM de su GPU (upscale, H3,
batches) y el chat nunca se descarga. Cuesta el doble, asi que solo merece la
pena si vas a generar mucho. Como conectarlos (puertos, URL del proxy, Hermes y
Open WebUI apuntando al otro pod) esta en la GUIA-AMIGO, apartado "DOS PODS EN
VEZ DE UNO".

El flujo clasico (secuencial) sigue siendo el mas seguro y es el que describe
esta guia: el LLM escribe el prompt, se libera, ComfyUI genera la imagen, se
libera ComfyUI y se vuelve al chat. Todo se hace desde el navegador y, si algo
falla, Hermes lo diagnostica y repara.

--------------------------------------------------------------------------------
 1. EL FLUJO COMPLETO (texto -> imagen)
--------------------------------------------------------------------------------

Paso 1 — Pide el prompt al LLM
  Abre Open WebUI (https://<pod>-8080.proxy.runpod.net) o el terminal con:
      hermes
  Y pide, por ejemplo:
      "Convierte esta idea en un prompt para Krea 2: mujer en lencería en un
       dormitorio, luz de ventana, foto de móvil, estilo amateur."
  Hermes tiene la skill `krea2-prompt`: devuelve UN párrafo en inglés de 60-110
  palabras, listo para pegar. No añade explicaciones.

  Si usas Open WebUI en vez de Hermes, pide lo mismo al modelo
  qwen3.8-27b-uncensored: "genera un prompt en inglés para Krea 2..." y copia
  solo el párrafo.

Paso 2 — Libera la VRAM del LLM (obligatorio en 48 GB)
  En el terminal del pod:
      ollama stop qwen3.8-27b-uncensored
  Comprueba que se ha descargado:
      ollama ps
  (La tabla debe quedar vacía o sin ese modelo.)

Paso 3 — Genera en ComfyUI
  Abre https://<pod>-8188.proxy.runpod.net/
  - Arrastra `krea2_biglove_t2i.json` al lienzo si no está ya abierto.
  - Pega el prompt en el nodo [7] "Prompt positivo".
  - Ajusta resolución en [9] (832x1216 retrato, 1216x832 horizontal).
  - Pulsa "Queue".
  - La primera generación tarda 1-3 minutos (carga 26 GB de modelo en VRAM).
  - Resultado en /root/apps/ComfyUI/output/ y en el visor del nodo SaveImage.

Paso 4 — Vuelve al chat
  Antes de preguntar otra cosa al LLM, libera ComfyUI:
  - En ComfyUI: menú -> "Free model and node cache".
  - O en el terminal:
      curl -X POST http://localhost:8188/free -H 'Content-Type: application/json' \
        -d '{"unload_models":true,"free_memory":true}'
  Luego el LLM volverá a cargar solo cuando le escribas.

Regla mental:
  CHAT (LLM cargado)  ->  ollama stop  ->  IMAGEN (ComfyUI cargado)
  ->  ComfyUI free    ->  CHAT ...

--------------------------------------------------------------------------------
 2. EDITAR UNA FOTO EXISTENTE (KreaEdit)
--------------------------------------------------------------------------------

  1. Sube tu foto:
     - Arrástrala al nodo [93] LoadImage, o
     - cópiala a /root/apps/ComfyUI/input/ y selecciónala en el desplegable.
  2. Abre KreaEdit.json.
  3. En [84] Krea2EditGroundedEncode escribe qué quieres:
       "la misma mujer, ahora sentada en el sofá, luz cálida de lámpara,
        foto de móvil, sin cambiar su cara ni el pelo"
     Cuanto más concreta sea la instrucción, mejor conserva la identidad.
     El LoRA [106] (krea2_identity_edit_v2) y el parche [79] son los que
     mantienen la cara; no los quites salvo que quieras otra cosa.
  4. Ajusta el ratio en [83] (2:3 retrato por defecto).
  5. Queue. Para una versión grande usa el workflow separado
     krea2_biglove_upscale_fd.json (upscale 4x + FaceDetailer).

Nota: KreaEdit no es un "inpainting" clásico; re-genera la escena guiándose por
la imagen y el texto. Para cambios muy locales (quitar una etiqueta, cambiar un
tatuaje) ComfyUI tiene workflows específicos que no están en este kit.

--------------------------------------------------------------------------------
 3. PROMPTS: CÓMO PEDIRLOS BIEN
--------------------------------------------------------------------------------

Krea 2 responde a lenguaje natural, no a listas de tags. Estructura:

  sujeto + acción/pose -> cuerpo y detalles -> ropa/estado -> cámara/ángulo ->
  escenario -> luz/color -> medio/estética

Ejemplo de idea en español:
  "chica rubia en la playa al atardecer, bikini mojado, foto de móvil"

Prompt que debería devolver el LLM:
  "Amateur smartphone photograph of a blonde woman standing at the shoreline at
   sunset, wet bikini clinging to her body, salt water droplets on tanned skin,
   medium full-body shot from a slightly low angle, turbulent waves behind her,
   warm golden backlight with soft lens flare, candid vacation photo aesthetic,
   slight motion blur, realistic skin texture."

Negativo recomendado (nodo [8]):
  "blurry, low quality, deformed, watermark, text, oversaturated, cartoon,
   extra fingers, bad anatomy"

Consejos:
- 60-110 palabras. Más largo no es mejor.
- Si quieres NSFW explícito, dilo en la idea; la skill está configurada para
  describirlo de forma visual y directa.
- Para variaciones, cambia UNA cosa por tirada (pose, luz, ropa) y mantén la
  seed fija para comparar.
- Para más realismo: "amateur smartphone photo, candid, natural skin texture,
  slight motion blur". Para más limpio: "studio photo, softbox lighting, sharp
  focus".

--------------------------------------------------------------------------------
 4. PEDIRLE AYUDA A HERMES
--------------------------------------------------------------------------------

Hermes está instalado y configurado con el modelo local. Se abre con:

    hermes

Cosas que puedes preguntarle (en español):

  - "Revisa si el setup está bien y arréglalo si algo falla."
      -> ejecuta `bash /root/doctor.sh --fix`, interpreta el resultado y
         arranca Ollama/Open WebUI/ComfyUI si están caídos.

  - "ComfyUI no responde, ¿qué hago?"
      -> mira el puerto, el log y reinicia el servicio.

  - "Me sale CUDA out of memory al generar."
      -> comprueba `ollama ps`, para el LLM y te dice cómo liberar VRAM.

  - "Convierte esta idea en un prompt para Krea 2: ..."
      -> usa la skill `krea2-prompt`.

  - "¿Cómo activo el upscale de KreaEdit?"
      -> consulta /root/docs/NODOS-COMFY.md y te explica los nodos.

  - "¿Qué es el nodo KSampler y qué toco?"
      -> idem.

Documentos que Hermes puede leer:
    /root/GUIA-AMIGO.txt
    /root/docs/NODOS-COMFY.md
    /root/docs/USO-LLM-COMFY.md
    /root/doctor.sh

Si Hermes no arranca o el modelo no responde:
    bash /root/doctor.sh --fix
    ollama list
    hermes config get model.default

--------------------------------------------------------------------------------
 5. COMANDOS ÚTILES
--------------------------------------------------------------------------------

Ver qué está cargado en la GPU:
    ollama ps
    nvidia-smi --query-gpu=memory.used --format=csv,noheader

Parar el LLM:
    ollama stop qwen3.8-27b-uncensored

Liberar ComfyUI:
    curl -X POST http://localhost:8188/free -H 'Content-Type: application/json' \
      -d '{"unload_models":true,"free_memory":true}'

Ver logs:
    tail -20 /root/logs_ollama.log
    tail -20 /root/logs_openwebui.log
    tail -20 /root/logs_comfyui.log

Diagnóstico completo:
    bash /root/doctor.sh --fix

Reinstalar/actualizar sin perder nada (idempotente):
    curl -fsSL https://huggingface.co/Crisdxdxxd/stack-amigo/resolve/main/instalar-stack-llm.sh | STACK=comfy bash
    (pedirá CIVITAI_API_KEY si falta; no vuelve a bajar lo que ya está)

--------------------------------------------------------------------------------
 6. EJEMPLO DE SESIÓN COMPLETA
--------------------------------------------------------------------------------

  1. Abres Open WebUI y pides a qwen3.8:
       "Prompt Krea 2: mujer de espaldas en una ducha, pelo mojado, luz fría,
        foto amateur."
  2. Copias el párrafo en inglés.
  3. Terminal:  ollama stop qwen3.8-27b-uncensored
  4. Abres ComfyUI :8188, workflow t2i, pegas el prompt, Queue.
  5. En 2 minutos tienes la imagen en output/.
  6. Menú de ComfyUI -> "Free model and node cache".
  7. Vuelves a Open WebUI y sigues chateando.

Si algo no cuadra en cualquier paso:
    hermes
    > "Revisa el setup y dime qué está mal."

## ComfyUI tras cerrar la conexión

Los servicios NO deben arrancarse con `nohup ... &` a secas: si el shell que los
lanza es una terminal de Hermes, mueren al cerrar la sesión. Todos los scripts
usan ahora `setsid nohup ... &`. Para relanzar a mano:

    bash /root/scripts/comfyui_up.sh        # idempotente, desacoplado

## Ejecutar un workflow del canvas desde la terminal

`/root/scripts/graph2api.py` convierte un workflow en formato gráfico (el que se
arrastra al canvas) al formato API y lo ejecuta:

    python3 /root/scripts/graph2api.py "/root/apps/ComfyUI/user/default/workflows/KreaEdit.json" \
        --prefix mi_prueba --seed 123

Sirve para verificar que un workflow funciona sin abrir el navegador. Ojo: los
nodos con combo dinámico (ResizeImageMaskNode) necesitan la tabla OVERRIDES.

## Modelos Krea-2 (sin Civitai)

- `krea2_turbo_fp8_scaled.safetensors` (13 GB, Comfy-Org/Krea-2, público): turbo,
  8 pasos, cfg 1.0, sampler er_sde/beta. Es el que usan los workflows del kit.
- LoRAs de edición: `krea2_identity_edit_v2`, `krea2_general_edit_v2`
  (conradlocke/krea2-identity-edit, públicos).
- bigLove krealife1 (24 GB) sale del repo privado y necesita HF_TOKEN.
- `/root/compartir/adaptar_workflows.py <workflows> <models>` reapunta los
  workflows al modelo instalado y hace bypass de LoRAs ausentes. NO sustituye
  modelos que no sean de la familia Krea2 (p. ej. MiniMax H3 de vídeo).
