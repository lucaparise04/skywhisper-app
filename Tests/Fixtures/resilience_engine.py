#!/usr/bin/env python3
"""Motor falso de resistencia: mismo protocolo, un solo hilo (como el real), con fallos programados.
Entorno: HARNESS_STATE = carpeta de estado (contadores entre relanzamientos y registro de operaciones `ops.log`).
Modo (--mode): ok | hang-first-transcribe | slow-first:<s> | die-first-transcribe | die-first-clean | clean-slow-first:<s> | die-on-start
Lo «primero» se cuenta entre procesos con un archivo: el relanzado ya no lo sufre (así se ve si la app se recupera)."""
import json, os, sys, time

state = os.environ["HARNESS_STATE"]
mode = "ok"
for i, a in enumerate(sys.argv):
    if a == "--mode": mode = sys.argv[i + 1]
os.makedirs(state, exist_ok=True)

def log(op):
    with open(os.path.join(state, "ops.log"), "a") as f: f.write("%d %s %s\n" % (os.getpid(), op, time.time()))

def first(name):
    p = os.path.join(state, "first-" + name)
    if os.path.exists(p): return False
    open(p, "w").close(); return True

def reply(o): sys.stdout.write(json.dumps(o) + "\n"); sys.stdout.flush()

log("start")
if mode == "die-on-start": os._exit(7)
for line in sys.stdin:
    try: m = json.loads(line)
    except ValueError: continue
    op, rid = m.get("op"), m.get("id")
    if op == "cancel": log("cancel"); continue
    log(op)
    if op == "hello": reply({"id": rid, "ok": True, "protocol": 1})
    elif op == "warm": time.sleep(float(os.environ.get("HARNESS_WARM_S", "0"))); reply({"id": rid, "ok": True})
    elif op == "transcribe":
        if mode == "die-first-transcribe" and first("tr"): os._exit(9)
        if mode == "hang-first-transcribe" and first("tr"): time.sleep(3600)
        if mode.startswith("slow-first:") and first("tr"): time.sleep(float(mode.split(":")[1]))
        reply({"id": rid, "ok": True, "text": "hola mundo desde el motor falso", "language": "es", "engine_ms": 1})
    elif op == "clean":
        if mode == "die-first-clean" and first("cl"): os._exit(9)
        if mode.startswith("clean-slow-first:") and first("cl"): time.sleep(float(mode.split(":")[1]))
        reply({"id": rid, "ok": True, "text": " ".join(str(m.get("text", "")).split()), "clean_ms": 1, "cache_hit": True, "prompt_tokens": 1, "gen_tokens": 1})
    elif op == "count_tokens": reply({"id": rid, "ok": True, "tokens": 2, "max": 223})
    elif op == "shutdown": reply({"id": rid, "ok": True}); break
