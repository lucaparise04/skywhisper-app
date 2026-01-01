#!/usr/bin/env python3
"""Cliente del protocolo del ayudante (una línea JSON por pedido). Lo usan la medida y probar-aislado.sh.
Uso: cliente_motor.py --whisper-model DIR [--clean-model DIR] [--warm] [--wav A.wav …] [--clean-texto T] -- <comando que lanza el ayudante…>
Imprime UN objeto JSON en la salida estándar. Código de salida 2 si el ayudante muere (con el final de su stderr)."""
import argparse, json, subprocess, sys, time

ap = argparse.ArgumentParser()
ap.add_argument("--whisper-model", required=True)
ap.add_argument("--clean-model", default=None)
ap.add_argument("--warm", action="store_true", help="cargar la voz antes de medir las transcripciones")
ap.add_argument("--wav", nargs="*", default=[])
ap.add_argument("--clean-texto", default=None)
ap.add_argument("--footprint", action="store_true")
ap.add_argument("cmd", nargs=argparse.REMAINDER)
a = ap.parse_args()
cmd = [c for c in a.cmd if c != "--"] + ["--whisper-model", a.whisper_model]
if a.clean_model: cmd += ["--clean-model", a.clean_model]
t0 = time.time()
p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE, text=True, bufsize=1)
n = [0]

def call(d):
    n[0] += 1; d["id"] = n[0]
    p.stdin.write(json.dumps(d) + "\n"); p.stdin.flush()
    t = time.time(); line = p.stdout.readline()
    if not line:
        print(json.dumps({"muerto": True, "stderr": p.stderr.read()[-800:]})); sys.exit(2)
    r = json.loads(line); r["_s"] = round(time.time() - t, 3); return r

def footprint_mb():
    kids = subprocess.run(["/usr/bin/pgrep", "-P", str(p.pid)], capture_output=True, text=True).stdout.split()
    best = 0
    for k in [str(p.pid)] + kids:
        o = subprocess.run(["/usr/bin/footprint", "-p", k], capture_output=True, text=True).stdout
        for l in o.splitlines():
            if "phys_footprint:" in l:
                v = l.split("phys_footprint:")[1].strip().split()
                num = float(v[0].replace(",", ".")); best = max(best, num * (1024 if v[1].upper().startswith("G") else 1))
    return round(best)

out = {}
h = call({"op": "hello"}); out["hello_ok"] = h.get("ok"); out["versions"] = h.get("versions"); out["hello_s"] = round(time.time() - t0, 3)
if a.warm: out["warm_s"] = call({"op": "warm"})["_s"]
out["transcripciones"] = []
for w in a.wav:
    r = call({"op": "transcribe", "wav": w, "language": None})
    out["transcripciones"].append({"wav": w.rsplit("/", 1)[-1], "ok": r.get("ok"), "texto": r.get("text"), "engine_ms": r.get("engine_ms"), "total_s": r["_s"]})
if a.footprint and a.wav: out["footprint_voz_mb"] = footprint_mb()
if a.clean_model and a.clean_texto is not None:
    c = call({"op": "warm", "clean": True, "instruction": "Limpia el texto.", "languages": ["es"]}); out["warm_clean_ok"] = c.get("ok")
    cl = call({"op": "clean", "text": a.clean_texto, "language": "es", "instruction": "Quita muletillas.", "budget_ms": 30000})
    out["clean"] = {"ok": cl.get("ok"), "texto": cl.get("text"), "clean_ms": cl.get("clean_ms")}
    if a.footprint: out["footprint_voz_y_limpieza_mb"] = footprint_mb()
p.stdin.close(); time.sleep(1.0)
if p.poll() is None: p.terminate()
print(json.dumps(out, ensure_ascii=False))
