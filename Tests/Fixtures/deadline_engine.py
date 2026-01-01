#!/usr/bin/env python3
"""Motor falso con plazos: mismo protocolo, un solo hilo. Registro de operaciones en DEADLINE_STATE/ops.log.
--mode: ok | warm-hangs-on-relaunch (el 2.º arranque en adelante nunca contesta a warm) | warm-error:<codigo> | hang-transcribe (siempre) | clean-slow:<s> (la limpieza tarda siempre) | slow-transcribe:<s> (siempre)"""
import json, os, sys, time

state = os.environ["DEADLINE_STATE"]
mode = "ok"
for i, a in enumerate(sys.argv):
    if a == "--mode": mode = sys.argv[i + 1]
os.makedirs(state, exist_ok=True)

def log(op):
    with open(os.path.join(state, "ops.log"), "a") as f: f.write("%d %s\n" % (os.getpid(), op))

def reply(o): sys.stdout.write(json.dumps(o) + "\n"); sys.stdout.flush()

log("start")
for line in sys.stdin:
    try: m = json.loads(line)
    except ValueError: continue
    op, rid = m.get("op"), m.get("id")
    if op == "cancel": log("cancel"); continue
    log(op)
    if op == "hello": reply({"id": rid, "ok": True, "protocol": 1})
    elif op == "warm":
        if mode == "warm-hangs-on-relaunch" and open(os.path.join(state, "ops.log")).read().count(" start") >= 2: time.sleep(3600)
        if mode.startswith("warm-error:"): reply({"id": rid, "ok": False, "error": mode.split(":")[1]})
        else: reply({"id": rid, "ok": True})
    elif op == "transcribe":
        if mode == "hang-transcribe": time.sleep(3600)
        if mode.startswith("slow-transcribe:"): time.sleep(float(mode.split(":")[1]))
        reply({"id": rid, "ok": True, "text": "hola mundo desde el motor de plazos", "language": "es", "engine_ms": 1})
    elif op == "clean":
        if mode.startswith("clean-slow:"): time.sleep(float(mode.split(":")[1]))
        reply({"id": rid, "ok": True, "text": " ".join(str(m.get("text", "")).split()), "clean_ms": 1})
    elif op == "shutdown": reply({"id": rid, "ok": True}); break
