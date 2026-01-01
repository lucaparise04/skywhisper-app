#!/usr/bin/env python3
"""Ayudante falso para pruebas (sin modelos): habla el mismo protocolo de líneas de JSON.
Modo por `--mode`: ok | empty | halluc-silence (texto de alucinación con señales de silencio) | voice-signals (texto real con señales de voz) | die-on-transcribe | hang-on-transcribe | slow:<segundos> | die-after-hello
Limpieza (`clean`), por `--clean-mode`: echo (devuelve el texto con espacios normalizados) | answer (contesta: «Claro, aquí tienes…») |
translate (devuelve una frase en inglés) | die | empty. El retardo simulado es `SW_FAKE_CLEAN_DELAY_MS` (o `--clean-delay-ms`): si pasa
de `budget_ms`, el falso espera el presupuesto y contesta `budget`, igual que el ayudante real."""
import json, sys, time, os

mode = "ok"
clean_mode = "echo"
clean_delay_ms = int(os.environ.get("SW_FAKE_CLEAN_DELAY_MS", "0"))
for i, a in enumerate(sys.argv):
    if a == "--mode":
        mode = sys.argv[i + 1]
    if a == "--clean-mode":
        clean_mode = sys.argv[i + 1]
    if a == "--clean-delay-ms":
        clean_delay_ms = int(sys.argv[i + 1])

def reply(o):
    sys.stdout.write(json.dumps(o) + "\n"); sys.stdout.flush()

for line in sys.stdin:
    try:
        m = json.loads(line)
    except ValueError:
        continue
    op, rid = m.get("op"), m.get("id")
    if op == "cancel":
        continue
    if op == "hello":
        reply({"id": rid, "ok": True, "protocol": 1, "models": {"whisper": "fake"}})
        if mode == "die-after-hello":
            os._exit(3)
    elif op == "warm":
        reply({"id": rid, "ok": True})
    elif op == "transcribe":
        if mode == "die-on-transcribe":
            os._exit(9)
        if mode == "hang-on-transcribe":
            time.sleep(3600)
        if mode.startswith("slow:"):
            time.sleep(float(mode.split(":")[1]))
        text = "" if mode == "empty" else "hola mundo desde el ayudante falso"
        lang = m.get("language") or ("it" if mode == "italian" else "es")
        out = {"id": rid, "ok": True, "text": text, "language": lang, "engine_ms": 1,
               "bias_tokens": 2 * len(str(m.get("bias", "")).split()), "bias_truncated": False}
        # Señales de la puerta de voz: solo si la petición no las apaga, como el ayudante real.
        if mode in ("halluc-silence", "voice-signals") and m.get("signals", True) is not False:
            silent = mode == "halluc-silence"
            out["text"] = "Thank you." if silent else "Nos vemos mañana a las diez."
            out["language"] = "en" if silent else "es"
            out["signals"] = {"duration_s": 1.0, "voiced_s": 0.0 if silent else 0.8, "voiced_frac": 0.0 if silent else 0.8,
                              "voiced_run_s": 0.0 if silent else 0.8, "rms_dbfs": -55.0 if silent else -20.0, "peak_dbfs": -40.0 if silent else -5.0,
                              "language_prob": 0.7 if silent else 0.99, "language_top": "en" if silent else "es", "language_top_prob": 0.4 if silent else 0.99,
                              "segments": [{"start": 0.0, "end": 1.0, "no_speech_prob": 1e-10, "avg_logprob": -0.4 if silent else -0.15, "compression_ratio": 0.6}]}
        reply(out)
    elif op == "count_tokens":
        # Contador falso y determinista: una «palabra» (trozo entre espacios) = 2 tokens. El tope es el real.
        reply({"id": rid, "ok": True, "tokens": 2 * len(str(m.get("text", "")).split()), "max": 223})
    elif op == "clean":
        if clean_mode == "die":
            os._exit(9)
        budget = m.get("budget_ms")
        if clean_delay_ms > 0:
            if budget is not None and clean_delay_ms > budget:
                time.sleep(budget / 1000.0)
                reply({"id": rid, "ok": False, "error": "budget", "clean_ms": budget})
                continue
            time.sleep(clean_delay_ms / 1000.0)
        t = " ".join(str(m.get("text", "")).split())
        if clean_mode == "answer":
            t = "Claro, aquí tienes la respuesta que me pides sobre ese asunto: " + t
        elif clean_mode == "translate":
            t = "Well, I think we should move the meeting to Thursday because half of the team is away on Wednesday"
        elif clean_mode == "empty":
            t = ""
        reply({"id": rid, "ok": True, "text": t, "clean_ms": clean_delay_ms or 1, "cache_hit": bool(m.get("cache", True)),
               "prompt_tokens": 10, "gen_tokens": len(t.split())})
    elif op == "shutdown":
        reply({"id": rid, "ok": True}); sys.exit(0)
    else:
        reply({"id": rid, "ok": False, "error": "unknown_op"})
