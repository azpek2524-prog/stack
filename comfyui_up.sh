#!/usr/bin/env bash
# Arranca ComfyUI DESACOPLADO de la sesion Hermes (setsid), para que no muera
# cuando se cierra la conexion/terminal. Idempotente: si ya responde, no hace nada.
LOG=/root/logs_comfyui.log
if curl -s -m 2 http://127.0.0.1:8188/system_stats >/dev/null 2>&1; then
    echo "ComfyUI ya responde en :8188"
    exit 0
fi
cd /root/apps/ComfyUI || exit 1
setsid ./venv/bin/python main.py --listen 0.0.0.0 --port 8188 >> "$LOG" 2>&1 < /dev/null &
echo "lanzado pid $!"
for i in $(seq 1 90); do
    if curl -s -m 2 http://127.0.0.1:8188/system_stats >/dev/null 2>&1; then
        echo "LISTO tras ${i}s"
        exit 0
    fi
    sleep 1
done
echo "NO responde tras 90s; ultimas lineas:" >&2
tail -15 "$LOG" >&2
exit 1
