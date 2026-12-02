# Nodos de los workflows de ComfyUI (Krea 2) — explicados uno a uno

Este documento explica qué hace cada nodo de las plantillas que se instalan con
`STACK=comfy`, qué parámetros puedes tocar y cómo se conectan entre sí.

Los workflows están en:

    /root/apps/ComfyUI/user/default/workflows/
      - krea2_biglove_t2i.json          texto -> imagen
      - KreaEdit.json                   imagen + texto -> imagen editada
      - krea2_biglove_upscale_fd.json   texto -> imagen -> upscale 4x + caras

Se abren en ComfyUI arrastrando el archivo al lienzo, o desde el menú
"Workflows" de la izquierda.

--------------------------------------------------------------------------------
 CONCEPTOS BÁSICOS
--------------------------------------------------------------------------------

- Un workflow es un GRAFO: los nodos se conectan por cables. Cada cable lleva un
  tipo de dato (MODEL, CLIP, VAE, CONDITIONING, LATENT, IMAGE...).
- Un nodo con borde ROJO significa que falta un modelo o un nodo personalizado.
- `mode = 4` significa BYPASS: el nodo se salta y deja pasar el dato del mismo
  tipo. Es la forma de desactivar un LoRA o un grupo de upscale sin borrarlo.
- `mode = 2` significa MUTE: el nodo no se ejecuta y no deja pasar nada.
- El botón "Queue" ejecuta el grafo; "Queue (front)" lo pone primero.
- Los resultados se guardan en `/root/apps/ComfyUI/output/`.

--------------------------------------------------------------------------------
 1) krea2_biglove_t2i.json — TEXTO A IMAGEN
--------------------------------------------------------------------------------

Flujo: modelo + texto -> sampler -> latente -> imagen -> archivo.

  [1] UNETLoader            Carga el modelo de difusión.
      - unet_name: bigLove_krealife1.safetensors (Krea 2, ~25 GB).
      - weight_dtype: default. No lo cambies salvo que sepas lo que haces.
      - Es el nodo que más VRAM ocupa. Si da OOM, libera el LLM (ver más abajo).

  [2] CLIPLoader             Carga el text encoder.
      - clip_name: qwen3vl_4b_fp8_scaled.safetensors
      - type: krea2 (IMPRESCINDIBLE; con otro tipo el prompt se interpreta mal).
      - Traduce tu texto a vectores que el modelo entiende.

  [3] VAELoader              Carga el VAE.
      - vae_name: qwen_image_vae.safetensors
      - Convierte entre el "latente" (espacio comprimido) y la imagen real.

  [4] LoraLoader (activo)    Aplica un LoRA encima del modelo.
      - lora_name: krea-smartphone-photo-slider.safetensors
      - strength_model / strength_clip: 1.0 / 1.0.
      - Este LoRA empuja el estilo a "foto de móvil". Bájalo a 0.5-0.7 si el
        estilo se come la escena; súbelo a 1.2 para más efecto.
      - Los LoRA se encadenan: cada uno recibe el modelo del anterior.

  [5] LoraLoader (bypass)    wetness_krea2_loraholic (no se descarga en el kit
      público). Está en mode=4. Si consigues el archivo, ponlo en mode=0 y
      ajusta sus strengths.

  [13] LoraLoader (bypass)   KreaAmateur_V2 (tampoco está en el kit público).
      Está en mode=4 por el mismo motivo.

  [6] LoraLoader (bypass)    Duplicado del smartphone; se deja bypass para no
      aplicarlo dos veces.

  [7] CLIPTextEncode (+)     Prompt positivo.
      - Escribe en INGLÉS, frases naturales (no tags separados por comas).
      - Orden recomendado: sujeto y acción -> cuerpo/detalles -> ropa/estado ->
        cámara/ángulo -> escenario -> luz/color -> estética/medio.
      - Para NSFW, sé concreto y visual; el modelo es "abliterated" (sin filtros).
      - 60-110 palabras suele ser el punto dulce.

  [8] CLIPTextEncode (-)     Prompt negativo.
      - Lista corta de defectos: blurry, low quality, deformed, watermark,
        text, extra fingers, bad anatomy.
      - No metas ahí lo que quieres; para eso está el positivo.

  [9] EmptyLatentImage       Lienzo vacío del que parte el sampler.
      - width x height: 832 x 1216 (retrato 2:3). Deben ser múltiplos de 16.
      - batch_size: 1. Súbelo a 2-4 para varias imágenes por tirada (más VRAM).
      - Para horizontal: 1216x832. Para cuadrado: 1024x1024.

  [10] KSampler              El motor de difusión.
      - seed: 42 + control "randomize" (cada cola usa una semilla nueva).
      - steps: 8. Krea 2 está destilado y funciona con pocos pasos. Si falta
        detalle, prueba 12-16; por encima de 20 no suele mejorar.
      - cfg: 1.0. Krea 2 usa guidance 1.0; subirlo a 1.5-2 puede quemar colores.
      - sampler_name: er_sde. scheduler: beta. No los cambies salvo pruebas.
      - denoise: 1.0 (generación desde cero). No lo bajes aquí.

  [11] VAEDecode             Latente -> imagen RGB usando el VAE.

  [12] SaveImage             Guarda el PNG.
      - filename_prefix: krea2_biglove. Los archivos van a output/ con un
        contador automático.

Consejo: para repetir una imagen que te gustó, fija la seed (control "fixed") y
cambia solo el prompt.

--------------------------------------------------------------------------------
 2) KreaEdit.json — IMAGEN + TEXTO -> IMAGEN EDITADA
--------------------------------------------------------------------------------

Flujo: cargas una foto -> se redimensiona -> se codifica como latente y como
referencia visual -> el texto "ancla" la escena -> sampler -> imagen final.

  [93] LoadImage             Carga tu imagen de referencia.
      - image: ejemplo.png (placeholder gris incluido).
      - Para usar la tuya: arrástrala al nodo o súbela a
        /root/apps/ComfyUI/input/ y selecciónala.
      - Cuanto más parecida sea la referencia a lo que quieres, mejor.

  [83] ResolutionSelector    Calcula ancho/alto a partir de un ratio.
      - aspect_ratio: 2:3 (Portrait Photo).
      - megapixels: 1.5 (resolución total aproximada).
      - multiple: 8 (redondea a múltiplos de 8).
      - Salidas width/height alimentan al resize y al latente.

  [77] ResizeImageMaskNode   Ajusta la imagen de entrada.
      - resize_type: scale dimensions, 1024x1024, crop center, método area.
      - Deja la imagen en el tamaño que espera el modelo.

  [56] CLIPLoader            qwen3vl_4b_fp8_scaled, type krea2.
  [57] VAELoader             qwen_image_vae.
  [55] UNETLoader            bigLove_krealife1 (el mismo modelo del t2i).

  [106] LoraLoaderModelOnly  Aplica el LoRA de edición.
      - lora_name: krea2_identity_edit_v2.safetensors.
      - strength: 1.0.
      - Este LoRA es lo que convierte a Krea 2 en un editor que conserva la
        identidad de la persona. Para editar objetos/escenas en vez de personas,
        cambia el archivo a krea2_general_edit_v2.safetensors.
      - Va entre el UNET [55] y el patch [79]. No lo quites.

  [73] VAEEncode             Codifica la imagen redimensionada como latente.
      - Su salida va a source_latent de [79].

  [79] Krea2EditModelPatch   "Parchea" el modelo con la imagen fuente.
      - model: viene de [106].
      - source_latent: viene de [73].
      - vae: [57]; source_image: [77]; target_latent: [82].
      - ref_boost / ref_boost_a: 1.0. Súbelos (>1) para parecerse más a la
        referencia; bájalos (<1) para dar más libertad.
      - fit_mode: fit (maneja ratios distintos; no lo cambies con estos pesos).
      - ref_position: aligned (trained). Para restagear a la persona con más
        libertad, prueba "beside (right of target)".
      - Su MODEL va al KSampler [53].

  [84] Krea2EditGroundedEncode   El nodo clave de la edición.
      - prompt: la instrucción de edición (en inglés). El text encoder VE la
        imagen mientras la lee, así que entiende "la mujer de la izquierda",
        "el coche del fondo", etc.
      - image: la imagen redimensionada de [77].
      - grounding_px: 768. Menos = obedece más la instrucción; más = conserva
        mejor la identidad. Para personas prueba 1024; para cambios de escena
        tozudos, 512.
      - system_prompt: vacío (usa el prompt de entrenamiento). Avanzado.
      - Es el nodo que debes editar para pedir la edición.

  [105] Krea2EditGroundedEncode (negativo)  Segundo grounded encode con prompt
      vacío y la misma imagen. Es el "unconditional" que el modelo espera
      cuando subes cfg por encima de 1. Déjalo vacío; no lo borres.

  [82] EmptySD3LatentImage   Latente vacío 1024x1024 (punto de partida).
      - Recibe width/height del selector [83].
      - Su salida va al KSampler [53] y a target_latent de [79].

  [53] KSampler              Igual que en el t2i: 8 pasos, cfg 1.0, er_sde,
      beta, denoise 1.0. Genera la imagen nueva condicionada por [84] y por el
      modelo parcheado de [79].
      - Para quitar/borrar contenido con el modelo Raw: cfg 3 y ~20 pasos.
        Con bigLove (Turbo) a cfg 1 suele re-renderizar en vez de borrar.

  [54] VAEDecode             Latente -> imagen.
  [29] SaveImage             Guarda el resultado (prefijo krea2_edit).

  [97] Note                  Recordatorio del flujo. No se ejecuta.

Nota: la versión pública de KreaEdit NO incluye el grupo de upscale que tenía
la plantilla original. El upscale + FaceDetailer está en el workflow separado
krea2_biglove_upscale_fd.json, para no encadenar dos pasadas en el mismo grafo.

Para desactivar el parche de identidad (por ejemplo, para editar solo color o
estilo sin conservar la cara), pon el nodo [79] en mode=4 (bypass).
--------------------------------------------------------------------------------
 3) krea2_biglove_upscale_fd.json — T2I + UPSCALE + CARAS
--------------------------------------------------------------------------------

Es el workflow t2i con dos etapas extra al final:

  [14] UpscaleModelLoader         Carga 4x-UltraSharp.pth.
  [15] ImageUpscaleWithModel      Aplica el upscaler al resultado base (4x).
  [16] UltralyticsDetectorProvider Detecta caras.
      - model_name: bbox/face_yolov9c.pt.
  [17] FaceDetailer               Re-genera las caras detectadas a más detalle.
      - guide_size 512 / max_size 1024: tamaño de trabajo por cara.
      - steps 12, cfg 1.0, sampler er_sde, scheduler beta.
      - denoise 0.4: cuánto re-dibuja la cara. Súbelo si sale borrosa, bájalo
        si cambia demasiado a la persona.
      - feather 5: suaviza el pegado de la cara en la imagen.
      - bbox_threshold 0.5: sensibilidad del detector.
  [18] SaveImage                  Guarda la imagen final con las caras refinadas.

Los LoRA [5], [6] y [13] siguen en bypass, igual que en el t2i.

--------------------------------------------------------------------------------
 DIFERENCIAS CON EL REPO PRIVADO
--------------------------------------------------------------------------------

Tu repo privado tiene dos familias de workflows:

  A) FinePorn v4 (fineporn_krea2*.json)
     - Checkpoint: finepornV4INT8NVFP4BF16_v4Bf16.safetensors (Civitai 3197873).
     - LoRAs: igbadie-krea2-turbo (3068623), wetness (3079282),
       krea-smartphone (3151907) y KreaAmateur_V2.
     - Algunos de esos LoRA no están disponibles públicamente, por eso el kit
       público NO puede reproducir ese workflow exacto.

  B) KreaEdit / bigLove (KreaEdit.json)
     - Checkpoint: bigLove_krealife1.safetensors (Civitai 3153561).
     - Sin LoRAs obligatorios; solo el smartphone opcional.
     - Es el que se puede reconstruir de forma fiable con una API key de Civitai.

El kit público usa bigLove (familia Krea 2, el mismo del template de edición) y
adapta el t2i a ese checkpoint. Si quieres el FinePorn exacto, hay que compartir
los archivos que faltan desde un repo privado de modelos (ver COMO-COMPARTIR).

--------------------------------------------------------------------------------
 PROBLEMAS TÍPICOS
--------------------------------------------------------------------------------

"Nodo en rojo / missing node type"
  Falta un nodo personalizado. Ejecuta otra vez el instalador con STACK=comfy;
  es idempotente y clona lo que falte.

"Model not found" o "value not in list"
  Falta el archivo del modelo o el nombre no coincide. Comprueba:
    ls -lh /root/apps/ComfyUI/models/diffusion_models/
    ls -lh /root/apps/ComfyUI/models/loras/
  y que el nombre en el nodo sea exactamente el del archivo.

"CUDA out of memory"
  Casi siempre es el LLM de Ollama ocupando 30 GB. Antes de generar:
    ollama stop qwen3.8-27b-uncensored
  Y si acabas de generar y quieres volver a chatear, libera ComfyUI desde su
  menú ("Free model and node cache") o:
    curl -X POST http://localhost:8188/free -H 'Content-Type: application/json' \
      -d '{"unload_models":true,"free_memory":true}'

La imagen sale negra o ruido
  - CFG demasiado alto o sampler/scheduler cambiados: vuelve a 1.0 / er_sde / beta.
  - VAE incorrecto: debe ser qwen_image_vae.safetensors.
  - Modelo incompleto: revisa el tamaño del .safetensors.

El upscale no se aplica
  Los nodos del grupo Upscale están en mode=4. Actívalos (mode=0) o usa el
  Fast Bypasser.

--------------------------------------------------------------------------------
 CÓMO SE COMPLEMENTA CON EL LLM
--------------------------------------------------------------------------------

El LLM (Qwen3.8 en Ollama) no genera la imagen: genera el PROMPT y te ayuda a
iterar. El flujo es:

  idea en español -> Hermes/Ollama -> prompt en inglés -> nodo [7] o [84] ->
  ComfyUI -> imagen

Ventajas:
  - Traduce y expande ideas vagas a descripciones visuales concretas.
  - Genera negativos, variaciones de pose/cámara/luz y versiones más o menos
    explícitas.
  - Puede describir una imagen de referencia para que la edición sea coherente.

En la práctica NO caben los dos modelos a la vez en 48 GB:
  Qwen3.8 (31 GB) + bigLove (26 GB) + text encoder/VAE (~6 GB) > 46 GB.
  Por eso se usan en secuencia: prompt con el LLM -> liberar LLM -> generar en
  ComfyUI -> liberar ComfyUI -> volver a chatear.

Ver USO-LLM-COMFY.md para el flujo paso a paso y los comandos exactos.
