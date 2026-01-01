#!/usr/bin/env python3
"""Motor falso de F2. Apunta cada `transcribe` que recibe en F2_STATE/req.log (una línea JSON) y contesta con el idioma que le tocaría.
--mode: ok | close-stdin (cierra su entrada nada más arrancar y se queda dormido: escribirle da EPIPE, el caso del SIGPIPE)"""
import json, os, sys, time

state = os.environ["F2_STATE"]; mode = "ok"
for i, a in enumerate(sys.argv):
    if a == "--mode": mode = sys.argv[i + 1]
os.makedirs(state, exist_ok=True)
if mode == "close-stdin":
    os.close(0); time.sleep(30); sys.exit(0)
for line in sys.stdin:
    try: m = json.loads(line)
    except ValueError: continue
    op, rid = m.get("op"), m.get("id")
    if op == "hello": print(json.dumps({"id": rid, "ok": True, "protocol": 1}), flush=True)
    elif op == "warm": print(json.dumps({"id": rid, "ok": True}), flush=True)
    elif op == "transcribe":
        open(os.path.join(state, "req.log"), "a").write(json.dumps(m) + "\n")
        langs = m.get("languages") or ["es", "it", "en"]
        print(json.dumps({"id": rid, "ok": True, "text": "hola", "language": "+".join(langs[:2]), "engine_ms": 1}), flush=True)
    elif op == "shutdown": print(json.dumps({"id": rid, "ok": True}), flush=True); break
