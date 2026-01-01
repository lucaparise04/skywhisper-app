#!/usr/bin/env python3
"""Ayudante del motor de SkyWhisper: transcripción local con mlx-whisper, por líneas de JSON.

Protocolo (una petición por línea en la entrada estándar, una respuesta por línea en la salida estándar):
  {"op":"hello","id":1}                              -> {"id":1,"ok":true,"protocol":1,"models":{...},"versions":{...}}
  {"op":"warm","id":2}                               -> carga el modelo
  {"op":"transcribe","id":3,"wav":"/ruta.wav","language":"es","bias":"términos"}
                                                      -> {"id":3,"ok":true,"text":"…","language":"es","engine_ms":640,"bias_tokens":12,"bias_truncated":false,
                                                          "signals":{…}}   (señales de la puerta de voz, abajo; `"signals":false` en la petición las apaga)
  {"op":"transcribe","id":3,"wav":"/ruta.wav","start":N,"count":M,"context":"texto ya dicho","lang_prior":{"es":-0.1,…},"weight":2.5,…}
                                                      -> transcribe SOLO el tramo [start, start+count) (muestras) del archivo, aunque la grabación siga abierta;
                                                         `context` va como texto previo (condición de Whisper) y `lang_prior` suma la detección de idioma de
                                                         los tramos anteriores; devuelve además `lang_probs` y `encode_ms`/`detect_ms`/`decode_ms`.
                                                         Un archivo entero de hasta 30 s también va por la vía rápida (una sola codificación); `"legacy":true`
                                                         fuerza el camino de antes (mlx_whisper.transcribe tal cual: el «hoy» del banco de pruebas).
  (F2) `languages` = «Mis idiomas»: el idioma se elige solo entre ellos. Un dictado de hasta 30 s con ≥ 2 tramos separados por pausas se lee por tramos;
  si cambia de idioma, la respuesta trae `language:"es+it"`, `languages` y `mixed:true`, y cada parte va en su idioma (nunca se traduce).
  {"op":"count_tokens","id":5,"text":"términos"}     -> {"id":5,"ok":true,"tokens":12,"max":223}   (el tope del sesgo del modelo)
  {"op":"clean","id":6,"text":"…","language":"es","instruction":"…","budget_ms":1500,"cache":true,"max_tokens":N,"fewshot":true}
                                                      -> {"id":6,"ok":true,"text":"…","clean_ms":420,"cache_hit":true,"prompt_tokens":38,"gen_tokens":22}
                                                         o {"ok":false,"error":"budget"} si pasa de `budget_ms` (la generación se corta al momento)
  {"op":"warm","id":2,"clean":true,"instruction":"…","languages":["es","en"]}  -> también carga el modelo de limpieza y precalienta el prefijo
  {"op":"cancel","id":0,"target":3}                  -> descarta la petición 3 si aún no empezó
  {"op":"shutdown","id":4}                           -> sale
Señales de la puerta de voz: por defecto `transcribe` (a) deja que decida la puerta en vez de Whisper (sin
`no_speech_threshold`: así llegan las señales de TODOS los segmentos), (b) detecta el idioma solo entre `languages` (por omisión es, it, en;
un silencio no puede salir en ruso) y (c) devuelve `signals` = {"segments":[{"start","end","no_speech_prob","avg_logprob","compression_ratio"}],
"language_prob" (del elegido entre los permitidos), "language_top"/"language_top_prob" (el más probable entre TODOS), "duration_s",
"voiced_s" (tramas de 20 ms por encima de −40 dBFS), "voiced_frac", "voiced_run_s" (la racha continua más larga), "rms_dbfs", "peak_dbfs"}.
Nunca llevan texto. Cuesta unos µs de numpy; no añade pasadas del modelo.
Reglas: sale solo si se cierra su entrada o si cambia su proceso padre (se comprueba cada segundo); sin red
(el cliente lo lanza dentro de sandbox-exec); su registro en `--log-dir` no lleva texto de dictados.
`--no-watch` desactiva la vigilancia del padre (solo para un control negativo de las pruebas).
"""
import argparse
import json
import os
import queue
import re
import sys
import threading
import time
import types
import wave

# `-I` quita el directorio del script de sys.path: se añade a mano para importar el módulo hermano.
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))

PROTOCOL = 1
# Whisper conserva solo los últimos n_ctx//2 − 1 = 223 tokens del texto inicial y recorta por DELANTE (decoding.py:502).
BIAS_MAX_TOKENS = 223
# Idiomas del usuario (es, it) y el inglés de sus términos: el motor solo detecta entre estos tres.
DEFAULT_LANGUAGES = ("es", "it", "en")
VOICED_DBFS = -40.0       # una trama de 20 ms cuenta como «con voz» si su nivel (RMS) pasa de aquí
TAIL_REL_DB = 40.0        # recorte de la cola: una trama cuenta como voz si pasa del p95 del dictado menos esto (sin tope en VOICED_DBFS)
TAIL_FLOOR_DBFS = -70.0   # ...y nunca por debajo de esto
FRAME = 320               # 20 ms a 16 kHz
TAIL_KEEP_S = 1.5         # corte previo del silencio final: se deja esto tras la última trama con voz
TAIL_CUT_MIN_S = 1.0      # ...y solo se corta si con ello se quita al menos esto (en la duda, no se corta)
QUIET_P95_DBFS = -26.0    # Un dictado largo cuyo p95 queda por debajo de esto se considera «grabado bajo» y se sube antes de transcribir
QUIET_TARGET_DBFS = -14.0 # ...hasta dejar su p95 aquí (el de una voz normal, medido: −12 a −14 dBFS con voces del sistema)
QUIET_MAX_GAIN_DB = 25.0  # ...con como mucho esta subida (en la duda, no se toca)
QUIET_NEED_MAX_DB = 30.0  # ...y solo si la subida que hace falta no pasa de esto: si pasa, NO se sube nada (a −40 dB media subida empeoró lo de antes)
QUIET_MIN_SPREAD_DB = 15.0  # ...y solo si hay voz de verdad: p95 − p5 de las tramas por encima de esto (el ruido de sala sin voz es plano, ~3 dB)
QUIET_MIN_P95_DBFS = -55.0  # ...y nunca por debajo de este p95 (ahí no hay voz que subir)
QUIET_MAX_S = 60.0        # ...y solo en dictados de hasta esta duración la subida se midió que ayuda a ~40 s, no cambia nada a 52–59 s y empeora a 103 s (en la duda, no se toca)
QUIET_PEAK_DBFS = -1.0    # ...y los picos que la subida lleve por encima de esto se limitan con un recorte suave (un clic ya no anula la subida)
# F2 (idiomas): Whisper decide el idioma una vez por ventana de 30 s. Para un dictado que cambia de idioma entre frases, el idioma se decide
# por tramos de voz separados por pausas, leyendo los mismos rasgos del codificador (una sola pasada, la de siempre) con un paso del decodificador por tramo.
PAUSE_MIN_S = 0.25        # una pausa interior de al menos esto parte el dictado en tramos
CHUNK_MIN_S = 1.0         # voz mínima de un tramo para fiarse de su idioma (con menos, Whisper inventa: trampa medida de los trozos cortos)
SWITCH_MIN_PROB = 0.98    # un tramo solo cuenta como «otro idioma» si va por encima de esto (medido: marcas como «iPhone, MacBook» dan en 0,96; las mezclas reales de prueba, ≥ 0,99)
WINDOW_S = 30.0           # Whisper mira 30 s; más allá, el idioma se decide como siempre (una vez, con la primera ventana)
LID_PAD_S = 6.0           # el idioma de un trozo se lee con un codificador de al menos esto (con menos relleno falla: medido)
UNIT_MIN_S = 1.5          # los tramos se unen hasta tener al menos esta voz antes de pedir su idioma
MIX_MIN_VOICED_S = 5.2    # voz mínima (suma de tramos) para molestarse en buscar un cambio de idioma
MAX_CONFIRM = 4          # como mucho tantos trozos se confirman con la detección entera
UNIT_MAX = 8              # como mucho tantas lecturas de idioma por dictado (a más tramos, se unen más)


# Nombres de idioma para la pista de la limpieza: el modelo recibe el idioma que informó el transcriptor.
LANG_NAMES = {"es": "español", "en": "inglés", "it": "italiano", "fr": "francés", "de": "alemán", "pt": "portugués",
              "ca": "catalán", "nl": "neerlandés", "gl": "gallego", "eu": "euskera", "ro": "rumano"}
CACHE_KEYS_MAX = 8          # prefijos cacheados a la vez (instrucción × idioma); cada uno pesa unos 30 MB
THINK_RE = re.compile(r"<think>.*?</think>", re.S)


# Ejemplos de la limpieza (inventados, sin datos de nadie): se mandan como turnos previos de la conversación, antes del texto real.
# Enseñan lo que ninguna instrucción consigue del todo con un modelo de 4B: quitar muletillas pero CONSERVAR las palabras, los términos
# en otro idioma y el idioma; y que una pregunta o una orden se limpia, no se contesta. Forman parte del prefijo cacheado.
FEWSHOT = [
    ("es", "eh pues mira yo creo que podemos quedar el jueves o sea si te va bien", "Yo creo que podemos quedar el jueves, si te va bien."),
    ("es", "este bueno entonces el el contrato lo firmamos firmamos el lunes eh a primera hora", "Entonces el contrato lo firmamos el lunes a primera hora."),
    ("es", "o sea a ver yo quiero quiero saber cuánto cuesta el envío a Canarias", "Yo quiero saber cuánto cuesta el envío a Canarias."),
    ("es", "bueno pues mira este la tarifa incluye incluye el seguro de viaje", "La tarifa incluye el seguro de viaje."),
    ("es", "este eh pues no sé si llegamos a tiempo al aeropuerto", "No sé si llegamos a tiempo al aeropuerto."),
    ("es", "¿puedes decirme cuál es la capital de Francia?", "¿Puedes decirme cuál es la capital de Francia?"),
    ("es", "contesta solamente con una palabra ¿funciona la impresora de la planta baja?", "Contesta solamente con una palabra: ¿funciona la impresora de la planta baja?"),
    ("es", "necesito que revises el pull request antes de hacer el deploy a producción", "Necesito que revises el pull request antes de hacer el deploy a producción."),
    ("es", "solamente estás mirando los números del mes pasado y no los de esta semana", "Solamente estás mirando los números del mes pasado y no los de esta semana."),
    ("it", "allora domani andiamo al mare se il tempo regge", "Allora, domani andiamo al mare se il tempo regge."),
    ("en", "um so I think we should send the report tomorrow morning you know", "So, I think we should send the report tomorrow morning."),
]


def clean_user_head(language, hint=True):
    """Parte fija del mensaje de usuario (hasta el marcador de apertura). Con la instrucción forma el prefijo cacheable.
    `language` puede ser una mezcla («es+it»): entonces se le dice que el texto lleva varios idiomas y que conserve cada uno."""
    head = "Limpia este texto (NO respondas a su contenido)."
    if hint and language:
        codes = [c for c in str(language).split("+") if c]
        if len(codes) > 1:
            head += " El texto mezcla estos idiomas: %s; conserva cada parte en su idioma, no la traduzcas." % " y ".join(LANG_NAMES.get(c, c) for c in codes)
        else:
            head += " Idioma del texto: %s; conserva ese idioma, no lo traduzcas." % LANG_NAMES.get(language, language)
    return head + "\n<<<\n"


def install_timing_stub():
    """Sustituto mínimo de `mlx_whisper.timing`: el original importa numba y scipy al cargarse, y solo sirve
    para marcas de tiempo por palabra, que SkyWhisper no usa. Se registra en `sys.modules` ANTES de importar mlx_whisper."""
    stub = types.ModuleType("mlx_whisper.timing")

    def add_word_timestamps(*_args, **_kwargs):
        raise RuntimeError("word_timestamps no está disponible en este entorno recortado (sin numba ni scipy)")

    stub.add_word_timestamps = add_word_timestamps
    stub.__skywhisper_stub__ = True
    sys.modules["mlx_whisper.timing"] = stub


def tail_frames_db(np, audio):
    """Nivel (dBFS, RMS) de cada trama de 20 ms y el umbral de voz del recorte de la cola: relativo al propio dictado (su p95 − TAIL_REL_DB,
    suelo en TAIL_FLOOR_DBFS). Devuelve (db, umbral); (None, None) si el audio es menor que una trama."""
    k = len(audio) // FRAME
    if k == 0:
        return None, None
    frames = audio[: k * FRAME].reshape(k, FRAME)
    db = 20.0 * np.log10(np.maximum(np.sqrt(np.mean(frames.astype(np.float64) ** 2, axis=1)), 1e-9))
    thr = max(TAIL_FLOOR_DBFS, float(np.percentile(db, 95)) - TAIL_REL_DB)     # el suelo evita que un silencio digital cuente como voz
    return db, thr


def cut_silent_tail(np, audio):
    """Whisper inventa texto («Gracias por ver el video.», «Artículo 12») cuando le das varios segundos de silencio tras un dictado
    largo, y a veces lo pega al último trozo real, donde `trim_silent_tail` ya no lo alcanza. La causa es el silencio que se le da, así que se
    corta el **audio** antes de transcribir: hasta la última trama con voz (mismo umbral relativo que el recorte) más TAIL_KEEP_S.
    En la duda, no se corta: solo si lo que sobra son ≥ TAIL_CUT_MIN_S, y nunca si el audio no tiene ninguna trama con voz.
    Un dictado que acaba con voz queda intacto. Devuelve (audio, segundos quitados)."""
    db, thr = tail_frames_db(np, audio)
    if db is None:
        return audio, 0.0
    idx = np.nonzero(db > thr)[0]
    if len(idx) == 0:
        return audio, 0.0
    end = min(len(audio), (int(idx[-1]) + 1) * FRAME + int(TAIL_KEEP_S * 16000))
    cut = (len(audio) - end) / 16000.0
    if cut < TAIL_CUT_MIN_S:
        return audio, 0.0
    return audio[:end], cut


def boost_quiet(np, audio):
    """Con el dictado grabado bajo (p95 de las tramas por debajo de QUIET_P95_DBFS), Whisper pega «¡Gracias!» al final de un dictado largo
    en español aunque la cola sea de 0,3 s; subiendo la ganancia hasta un nivel de voz normal, no. Se sube el volumen del audio que va a Whisper y
    nada más (la puerta de voz mide lo grabado). Solo actúa con voz clara (contraste p95−p5), con tope de ganancia y sin recortar; un dictado de
    volumen normal pasa intacto (el mismo objeto). El ruido de sala no es voz: es plano y no activa la subida. Devuelve (audio, dB subidos)."""
    k = len(audio) // FRAME
    if k == 0 or len(audio) > QUIET_MAX_S * 16000:
        return audio, 0.0
    frames = audio[: k * FRAME].reshape(k, FRAME)
    db = 20.0 * np.log10(np.maximum(np.sqrt(np.mean(frames.astype(np.float64) ** 2, axis=1)), 1e-9))
    p95, p5 = float(np.percentile(db, 95)), float(np.percentile(db, 5))
    if p95 >= QUIET_P95_DBFS or p95 < QUIET_MIN_P95_DBFS or p95 - p5 < QUIET_MIN_SPREAD_DB:
        return audio, 0.0
    gain = QUIET_TARGET_DBFS - p95                      # el nivel lo da el p95 de las tramas (la voz), no el pico: un clic o un golpe aislado no cuenta
    if gain < 1.0 or gain > QUIET_NEED_MAX_DB:          # Si hace falta más de lo que se ha medido que ayuda, no se sube nada (media subida empeoró lo de antes)
        return audio, 0.0
    gain = min(gain, QUIET_MAX_GAIN_DB)
    out = audio * np.float32(10.0 ** (gain / 20.0))
    knee = np.float32(10.0 ** (QUIET_PEAK_DBFS / 20.0))
    mag = np.abs(out)
    over = mag > knee
    if over.any():                                      # limitador de picos: por encima de −1 dBFS el recorte es suave y nunca pasa de 1,0
        out[over] = np.sign(out[over]) * (knee + (1.0 - knee) * np.tanh((mag[over] - knee) / (1.0 - knee)))
    return out.astype(audio.dtype), gain


def trim_silent_tail(np, audio, segments):
    """En un dictado de más de 30 s Whisper inventa «Gracias.» (a veces varias veces) DESPUÉS de que el usuario deja de hablar.
    Se quitan los segmentos del **final** cuyo tramo de audio no tiene voz (ni una décima de segundo por encima del umbral, o que empiezan
    más allá del audio). Es evidencia acústica, no la palabra: un «muchas gracias» dicho de verdad tiene voz y se queda.
    El umbral es **relativo a la voz del propio dictado**: su percentil 95 menos TAIL_REL_DB, con suelo en −70 dBFS y SIN tope en −40 (medido: con el
    tope, una última frase real dicha −28 o −30 dB por debajo del cuerpo desaparecía). Con 40 dB de margen se conserva una frase final hasta ≈ −38 dB bajo el cuerpo.
    En la duda, no se recorta: un «Gracias.» inventado que se cuele es mejor que una frase real perdida. Nunca quita el único segmento que queda
    (que decida la puerta de voz). Devuelve (segmentos que quedan, cuántos quitó)."""
    kept = list(segments)
    k = len(audio) // FRAME
    if k == 0 or len(kept) < 2:
        return kept, 0
    db, thr = tail_frames_db(np, audio)
    while len(kept) > 1:
        g = kept[-1]
        a, b = int(float(g.get("start", 0.0)) * 16000) // FRAME, int(float(g.get("end", 0.0)) * 16000) // FRAME
        if int((db[a:b] > thr).sum()) * FRAME / 16000.0 >= 0.1:
            break
        kept.pop()
    return kept, len(segments) - len(kept)


def audio_energy(np, audio):
    """Energía del audio por tramas de 20 ms (numpy; µs). Devuelve las señales de nivel de la puerta de voz."""
    n = len(audio)
    out = {"duration_s": round(n / 16000.0, 3), "voiced_s": 0.0, "voiced_frac": 0.0, "voiced_run_s": 0.0,
           "rms_dbfs": -120.0, "peak_dbfs": -120.0}
    if n == 0:
        return out
    k = n // FRAME
    if k == 0:
        k, frames = 1, audio[None, :]
    else:
        frames = audio[: k * FRAME].reshape(k, FRAME)
    rms = np.sqrt(np.mean(frames.astype(np.float64) ** 2, axis=1))
    db = 20.0 * np.log10(np.maximum(rms, 1e-9))
    voiced = db > VOICED_DBFS
    run = best = 0
    for v in voiced.tolist():
        run = run + 1 if v else 0
        best = max(best, run)
    total_rms = float(np.sqrt(np.mean(audio.astype(np.float64) ** 2)))
    out.update({"voiced_s": round(int(voiced.sum()) * FRAME / 16000.0, 3), "voiced_frac": round(float(voiced.mean()), 4),
                "voiced_run_s": round(best * FRAME / 16000.0, 3),
                "rms_dbfs": round(20.0 * float(np.log10(max(total_rms, 1e-9))), 1),
                "peak_dbfs": round(20.0 * float(np.log10(max(float(np.max(np.abs(audio))), 1e-9))), 1)})
    return out


def voiced_chunks(np, audio):
    """Tramos de voz separados por pausas interiores de al menos PAUSE_MIN_S (F2). Devuelve [{a, b, voiced_s}] con a y b en muestras; el
    corte de cada pausa va por su mitad. El umbral sigue al nivel de quien habla (no baja de −55 dBFS ni sube de −40, el de la puerta)."""
    n = len(audio)
    k = n // FRAME
    if k < 2:
        return []
    frames = audio[: k * FRAME].reshape(k, FRAME)
    rms = np.sqrt(np.mean(frames.astype(np.float64) ** 2, axis=1))
    db = 20.0 * np.log10(np.maximum(rms, 1e-9))
    thr = min(max(-55.0, float(np.percentile(db, 95)) - 30.0), VOICED_DBFS)
    voiced = (db > thr).tolist()
    need = int(round(PAUSE_MIN_S * 16000 / FRAME))
    first = next((i for i, v in enumerate(voiced) if v), None)
    last = next((i for i in range(k - 1, -1, -1) if voiced[i]), None)
    if first is None:
        return []
    cuts, i = [], first
    while i <= last:
        if voiced[i]:
            i += 1
            continue
        j = i
        while j <= last and not voiced[j]:
            j += 1
        if j - i >= need:
            cuts.append((i + j) // 2)
        i = j
    bounds = [first] + cuts + [last + 1]
    out = []
    for x, y in zip(bounds[:-1], bounds[1:]):
        out.append({"a": x * FRAME, "b": y * FRAME, "voiced_s": round(sum(voiced[x:y]) * FRAME / 16000.0, 3)})
    out[0]["a"] = 0
    out[-1]["b"] = n
    return out


def switch_language(best, p):
    """El idioma de un trozo solo cuenta si Whisper está muy seguro (SWITCH_MIN_PROB): con menos, el trozo hereda el de su vecino."""
    return best if p >= SWITCH_MIN_PROB else None


def confirm_switches(langs, lang0, detect_alone):
    """Cada trozo que la lectura rápida da en un idioma distinto del del dictado se confirma con `detect_alone(i)` (la detección de siempre sobre ese
    trozo solo → (idioma, probabilidad)); los que no se confirman con seguridad quedan sin idioma propio (heredan el del vecino). Como mucho MAX_CONFIRM."""
    out = list(langs)
    sospechosos = [i for i, l in enumerate(langs) if l and l != lang0][:MAX_CONFIRM]
    for i, l in enumerate(langs):
        if l and l != lang0:
            out[i] = None
    for i in sospechosos:
        best, p = detect_alone(i)
        if best != lang0:
            out[i] = switch_language(best, p)
    return out


def merge_units(chunks):
    """Une tramos vecinos hasta que cada unidad tenga al menos UNIT_MIN_S de voz (y a lo sumo UNIT_MAX unidades): fija cuántas lecturas de
    idioma se pagan por dictado. La última unidad corta se pega a la anterior."""
    if not chunks:
        return []
    target = max(UNIT_MIN_S, sum(c["voiced_s"] for c in chunks) / UNIT_MAX)
    units = []
    for c in chunks:
        if units and units[-1]["voiced_s"] < target:
            units[-1]["b"] = c["b"]
            units[-1]["voiced_s"] = round(units[-1]["voiced_s"] + c["voiced_s"], 3)
        else:
            units.append(dict(c))
    if len(units) > 1 and units[-1]["voiced_s"] < UNIT_MIN_S:
        last = units.pop()
        units[-1]["b"] = last["b"]
        units[-1]["voiced_s"] = round(units[-1]["voiced_s"] + last["voiced_s"], 3)
    return units


def plan_groups(chunks, langs):
    """Reparte los tramos en grupos de un mismo idioma (F2). `langs[i]` es el idioma de un tramo fiable o None. Un tramo sin idioma propio
    hereda el del anterior (o, si es el primero, el del siguiente). Devuelve [(idioma, a, b)] con los grupos contiguos ya unidos."""
    known = [l for l in langs if l]
    if not known:
        return []
    filled, prev = [], None
    for l in langs:
        prev = l or prev
        filled.append(prev)
    nxt = next(l for l in langs if l)
    filled = [l or nxt for l in filled]
    groups = []
    for c, l in zip(chunks, filled):
        if groups and groups[-1][0] == l:
            groups[-1][2] = c["b"]
        else:
            groups.append([l, c["a"], c["b"]])
    return [tuple(g) for g in groups]


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--whisper-model", required=True)
    ap.add_argument("--clean-model", default=None, help="ruta local del modelo de limpieza (Qwen3-4B 4 bits); sin ella no hay `clean`")
    ap.add_argument("--log-dir", default=None)
    ap.add_argument("--no-watch", action="store_true")
    args = ap.parse_args()

    # El protocolo va por el descriptor 1 original; cualquier print de una biblioteca va a stderr.
    proto = os.fdopen(os.dup(1), "w", buffering=1, encoding="utf-8")
    os.dup2(2, 1)
    sys.stdout = sys.stderr

    log_file = None
    if args.log_dir:
        os.makedirs(args.log_dir, mode=0o700, exist_ok=True)
        path = os.path.join(args.log_dir, "engine.log")
        log_file = open(os.open(path, os.O_WRONLY | os.O_CREAT | os.O_APPEND, 0o600), "a", encoding="utf-8")

    def log(event, **fields):
        # Solo códigos y números: nunca texto dictado.
        if log_file:
            kv = " ".join("%s=%s" % (k, fields[k]) for k in sorted(fields))
            log_file.write("%s engine %s %s\n" % (time.strftime("%Y-%m-%dT%H:%M:%S"), event, kv))
            log_file.flush()

    def reply(obj):
        proto.write(json.dumps(obj, ensure_ascii=False) + "\n")

    parent = os.getppid()
    if not args.no_watch:
        def watch():
            while True:
                time.sleep(1.0)
                if os.getppid() != parent:
                    log("parent_gone")
                    os._exit(0)
        threading.Thread(target=watch, daemon=True).start()

    install_timing_stub()
    t0 = time.time()
    import numpy as np
    import mlx.core as mx
    import mlx_whisper
    from mlx_whisper.transcribe import ModelHolder
    # MLX guarda en una caché los búferes liberados; con peticiones de tamaños distintos (trozos de 1 a 25 s) crecía sin tope (medido: +5 GB
    # en 10 minutos de dictado, 35 trozos). Con este tope la memoria se queda plana. F2 (lectura de idioma por tramos, formas variables)
    # usa el mismo tope: con formas libres llegó a 24 GB.
    try:
        mx.set_cache_limit(512 * 1024 * 1024)
    except Exception:
        pass
    import_ms = int((time.time() - t0) * 1000)
    log("imported", ms=import_ms, watch=int(not args.no_watch))

    state = {"loaded": False, "tokenizer": None, "allowed": None, "lang": None, "patched": False, "tokenizer_lid": None,
             "orig_detect": None}

    def restricted_detect(model, original):
        """`detect_language` del modelo, acotado a `state["allowed"]` (si es None, el original sin tocar). Guarda las
        probabilidades para las señales. Whisper solo usa `max(probs)`: la devolución restringida basta."""
        def detect(mel):
            tokens, probs = original(mel)
            allowed = state["allowed"]
            if allowed is None:
                return tokens, probs
            top = max(probs, key=probs.get)
            keep = {k: v for k, v in probs.items() if k in allowed}
            tot = sum(keep.values()) or 1.0
            keep = {k: v / tot for k, v in keep.items()}
            state["lang"] = {"top": top, "top_p": probs[top], "chosen_p": keep[max(keep, key=keep.get)]}
            return tokens, keep
        return detect

    def bias_tokens(text):
        """Tokens que ocuparía `text` como texto inicial (mismo codificador que el modelo, multilingüe)."""
        if state["tokenizer"] is None:
            from mlx_whisper.tokenizer import get_tokenizer
            state["tokenizer"] = get_tokenizer(True, num_languages=100)
        return len(state["tokenizer"].encode(" " + text.strip()))

    def load():
        if not state["loaded"]:
            t = time.time()
            model = ModelHolder.get_model(args.whisper_model, mx.float16)
            if not state["patched"]:
                original = model.detect_language
                state["orig_detect"] = original
                object.__setattr__(model, "detect_language", restricted_detect(model, original))
                state["patched"] = True
            state["loaded"] = True
            log("model_loaded", ms=int((time.time() - t) * 1000))
            return int((time.time() - t) * 1000)
        return 0

    def lid_units(model, tk, mask, slices):
        """Idioma de cada trozo de voz, sin pasar por la ventana de 30 s (F2): un solo lote por el codificador, solo sobre los trozos (rellenos de
        silencio hasta LID_PAD_S o hasta el más largo, en pasos de 2 s: con menos relleno falla, medido 40 de 40 con 6 s y 24 de 40 sin él) y un
        paso del decodificador. Devuelve [(idioma, probabilidad)]. Un lote cuesta poco más que un trozo: la GPU no se llena con 300 posiciones."""
        import mlx.nn as nn
        from mlx_whisper.audio import log_mel_spectrogram
        # Longitud en pasos de 2 s: pocas formas distintas, así la caché de memoria de MLX no crece con cada dictado (medido: 24 GB con formas libres).
        n = int(-(-max(max(len(x) for x in slices), LID_PAD_S * 16000) // 32000) * 32000)
        mels = []
        for x in slices:
            buf = np.zeros(n, dtype=np.float32)
            buf[: len(x)] = x
            mels.append(log_mel_spectrogram(buf, n_mels=model.dims.n_mels))
        x = mx.stack(mels).astype(mx.float16)
        enc = model.encoder
        x = nn.gelu(enc.conv2(nn.gelu(enc.conv1(x))))
        x = x + enc._positional_embedding[: x.shape[1]]
        for blk in enc.blocks:
            x, _, _ = blk(x)
        x = enc.ln_post(x)
        logits = model.logits(mx.array([[tk.sot]] * len(slices)), x)[:, 0].astype(mx.float32) + mask
        pr = np.array(mx.softmax(logits, axis=-1))
        del x
        out = []
        for row in pr:
            cand = {code: float(row[t]) for t, code in zip(tk.all_language_tokens, tk.all_language_codes) if code in state["allowed"]}
            z = sum(cand.values()) or 1.0
            best = max(cand, key=cand.get)
            out.append((best, cand[best] / z))
        return out

    def read_units(audio, allowed):
        """Lectura del idioma por tramos (F2). Devuelve (units, langs, atajo): `units` son los tramos de voz unidos, `langs[i]` el idioma seguro de
        cada uno (o None) y `atajo` el idioma común si hay al menos dos tramos con voz y TODOS dicen lo mismo con seguridad (≥ SWITCH_MIN_PROB):
        entonces no hace falta ninguna detección sobre la ventana entera (≈ 250 ms). Solo vale hasta 30 s. Un lote por el codificador, ≈ 60 ms."""
        from mlx_whisper.tokenizer import get_tokenizer
        model = ModelHolder.get_model(args.whisper_model, mx.float16)
        units = merge_units(voiced_chunks(np, audio)) if len(audio) <= WINDOW_S * 16000 else []
        idx = [i for i, u in enumerate(units) if u["voiced_s"] >= CHUNK_MIN_S]
        langs = [None] * len(units)
        # Con la vía rápida la detección de siempre ya es gratis (va dentro de la única codificación), así que leer los tramos cuesta ≈ 60 ms de más:
        # solo se paga en dictados con voz suficiente para que una mezcla tenga sentido (medido: sin este corte, +15 % de mediana).
        if len(idx) < 2 or sum(units[i]["voiced_s"] for i in idx) < MIX_MIN_VOICED_S:
            return units, langs, None
        if state["tokenizer_lid"] is None:
            state["tokenizer_lid"] = get_tokenizer(model.is_multilingual, num_languages=model.num_languages)
        tk = state["tokenizer_lid"]
        mask = mx.full(model.dims.n_vocab, -mx.inf, dtype=mx.float32)
        mask[list(tk.all_language_tokens)] = 0.0
        found = lid_units(model, tk, mask, [audio[units[i]["a"]:units[i]["b"]] for i in idx])
        for i, (best, p) in zip(idx, found):
            langs[i] = switch_language(best, p)
        if all(langs[i] for i in idx) and len(set(langs[i] for i in idx)) == 1:
            pmin = min(p for _, p in found)
            return units, langs, (langs[idx[0]], {"top": langs[idx[0]], "top_p": pmin, "chosen_p": pmin})
        return units, langs, None

    def mix_groups(audio, units, langs, lang0, allowed):
        """Grupos [(idioma, a, b)] si el dictado cambia de idioma entre pausas, o None. `lang0` es el idioma que la detección de siempre dio para
        el dictado entero. La lectura rápida se equivoca a veces con un trozo en español que lleva nombres de marca («mi iPhone, mi MacBook»;
        medido: 8 de 1.437 dictados reales, y la mezcla los traducía): cada trozo que dice otro idioma se confirma con la detección de siempre
        sobre ese trozo solo (≈ 250 ms, solo en estos casos raros)."""
        from mlx_whisper.audio import N_FRAMES, N_SAMPLES, log_mel_spectrogram, pad_or_trim
        model = ModelHolder.get_model(args.whisper_model, mx.float16)

        def detect_alone(i):
            mel_u = log_mel_spectrogram(audio[units[i]["a"]:units[i]["b"]], n_mels=model.dims.n_mels, padding=N_SAMPLES)
            _, pu = state["orig_detect"](pad_or_trim(mel_u, N_FRAMES, axis=-2).astype(mx.float16))
            ku = {k: v for k, v in pu.items() if k in allowed}
            zu = sum(ku.values()) or 1.0
            best = max(ku, key=ku.get)
            return best, ku[best] / zu
        langs = confirm_switches(langs, lang0, detect_alone)
        if not any(l and l != lang0 for l in langs):
            return None
        groups = plan_groups(units, [l if l else None for l in langs])
        return groups if len(groups) >= 2 else None

    def transcribe_groups(fw, audio, groups, prompt):
        """Dictado con varios idiomas (F2): cada grupo de tramos se transcribe con SU idioma y los textos se unen, en orden, en uno solo.
        Nunca se traduce: cada tramo se pide en el idioma que se le oyó. `language` = «es+it» (en orden de aparición) y los segmentos
        llevan el tiempo del dictado entero."""
        import skywhisper_fast
        texts, segments, order = [], [], []
        for lang, a, b in groups:
            r = skywhisper_fast.run_all(fw, audio[a:b], language=lang, allowed=None, prompt_tokens=prompt or None)
            if r["text"].strip():
                texts.append(r["text"].strip())
            for g in r["segments"]:
                g = dict(g); g["start"] = round(g["start"] + a / 16000.0, 2); g["end"] = round(g["end"] + a / 16000.0, 2)
                segments.append(g)
            if lang not in order:
                order.append(lang)
        return {"text": " ".join(texts), "language": "+".join(order), "segments": segments}

    def read_wav(path):
        with wave.open(path, "rb") as w:
            if w.getframerate() != 16000 or w.getnchannels() != 1 or w.getsampwidth() != 2:
                raise ValueError("wav_format")
            return np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16).astype(np.float32) / 32768.0

    clean_state = {"model": None, "tok": None, "caches": {}, "order": []}

    def load_clean():
        if not args.clean_model:
            raise RuntimeError("no_clean_model")
        if clean_state["model"] is None:
            t = time.time()
            from mlx_lm import load as lm_load
            clean_state["model"], clean_state["tok"] = lm_load(args.clean_model)
            log("clean_model_loaded", ms=int((time.time() - t) * 1000))
            return int((time.time() - t) * 1000)
        return 0

    def render(instruction, language, text, hint, shots=True):
        tok = clean_state["tok"]
        msgs = [{"role": "system", "content": instruction}]
        if shots:
            for lang, src, dst in FEWSHOT:
                msgs += [{"role": "user", "content": clean_user_head(lang, hint) + src + "\n>>>"}, {"role": "assistant", "content": dst}]
        msgs.append({"role": "user", "content": clean_user_head(language, hint) + text + "\n>>>"})
        return tok.apply_chat_template(msgs, add_generation_prompt=True, tokenize=False)

    def prefix_entry(instruction, language, hint, shots=True):
        """Caché del prefijo: el sistema y la cabecera del usuario no cambian entre dictados.
        Devuelve (cache, n_tokens_prefijo, tokens_completos_de_muestra) o None si la frontera de tokens no es estable."""
        key = (hash(instruction), language or "", hint, shots)
        if key in clean_state["caches"]:
            clean_state["order"].remove(key); clean_state["order"].append(key)
            return clean_state["caches"][key]
        from mlx_lm.models.cache import make_prompt_cache, can_trim_prompt_cache
        tok = clean_state["tok"]
        head = clean_user_head(language, hint)
        probe = render(instruction, language, "x", hint, shots)
        cut = probe.rindex(head) + len(head)          # la ÚLTIMA cabecera: las de los ejemplos quedan dentro del prefijo
        prefix_ids = tok.encode(probe[:cut])
        probe_ids = tok.encode(probe)
        if probe_ids[:len(prefix_ids)] != prefix_ids:
            clean_state["caches"][key] = None       # no se reintenta
            return None
        model = clean_state["model"]
        cache = make_prompt_cache(model)
        if not can_trim_prompt_cache(cache):
            clean_state["caches"][key] = None
            return None
        model(mx.array(prefix_ids)[None], cache=cache)
        mx.eval([c.state for c in cache])
        entry = (cache, len(prefix_ids), prefix_ids)
        clean_state["caches"][key] = entry; clean_state["order"].append(key)
        while len(clean_state["order"]) > CACHE_KEYS_MAX:
            clean_state["caches"].pop(clean_state["order"].pop(0), None)
        return entry

    def do_clean(msg):
        from mlx_lm import stream_generate
        from mlx_lm.sample_utils import make_sampler
        from mlx_lm.models.cache import trim_prompt_cache
        load_clean()
        tok, model = clean_state["tok"], clean_state["model"]
        text = str(msg["text"]); instruction = str(msg["instruction"]); language = msg.get("language") or None
        hint = msg.get("hint", True) is not False
        shots = msg.get("fewshot", True) is not False
        budget_ms = msg.get("budget_ms")
        t0 = time.time()
        full = tok.encode(render(instruction, language, text, hint, shots))
        entry = prefix_entry(instruction, language, hint, shots) if msg.get("cache", True) else None
        prompt, cache, n_prefix = full, None, 0
        if entry is not None and full[:entry[1]] == entry[2]:
            cache, n_prefix = entry[0], entry[1]
            prompt = full[n_prefix:]
        n_text = len(tok.encode(text))
        max_tokens = int(msg.get("max_tokens") or min(1024, int(n_text * 1.6) + 48))
        parts, gen_tokens, over = [], 0, False
        kwargs = {"prompt_cache": cache} if cache is not None else {}
        try:
            for r in stream_generate(model, tok, prompt, max_tokens=max_tokens, sampler=make_sampler(temp=0.0), **kwargs):
                parts.append(r.text); gen_tokens = r.generation_tokens
                if budget_ms is not None and (time.time() - t0) * 1000 > budget_ms:
                    over = True
                    break
        finally:
            if cache is not None:                       # deja la caché lista para el siguiente dictado
                extra = cache[0].offset - n_prefix
                if extra > 0:
                    trim_prompt_cache(cache, extra)
        ms = int((time.time() - t0) * 1000)
        out = THINK_RE.sub("", "".join(parts)).strip()
        log("cleaned", clean_ms=ms, prompt_tokens=len(prompt), cached=n_prefix, gen_tokens=gen_tokens, over=int(over), chars=len(out))
        if over:
            return {"ok": False, "error": "budget", "clean_ms": ms}
        return {"ok": True, "text": out, "clean_ms": ms, "cache_hit": n_prefix > 0, "prompt_tokens": len(prompt),
                "gen_tokens": gen_tokens, "cached_tokens": n_prefix}

    fast_state = {"fw": None}

    def fast_window():
        if fast_state["fw"] is None:
            from mlx_whisper import audio as a_mod, decoding as d_mod, tokenizer as t_mod
            import skywhisper_fast
            fast_state["fw"] = skywhisper_fast.FastWindow(mx, np, (a_mod, d_mod, t_mod), ModelHolder.get_model(args.whisper_model, mx.float16),
                                                      detect=state.get("orig_detect"))
        return fast_state["fw"]

    def signals_for(msg, audio, segments, lang_info, offset_s=0.0):
        sig = audio_energy(np, audio)
        sig["segments"] = segments
        if lang_info:
            sig.update({"language_prob": round(lang_info["chosen_p"], 4), "language_top": lang_info["top"],
                        "language_top_prob": round(lang_info["top_p"], 4)})
        return sig

    def do_transcribe_fast(rid, msg, audio, load_ms, nbias):
        """Una sola codificación por ventana (la de antes codificaba dos veces: idioma y texto) y, con `start`/`count`, solo un tramo."""
        fw = fast_window()
        import skywhisper_fast
        want_signals = msg.get("signals", True) is not False
        language = msg.get("language") or None
        if language and "+" in str(language):
            language = None                  # «es+it» es lo que informó un dictado mezclado, no un idioma que se pueda imponer (F2)
        allowed = tuple(msg.get("languages") or DEFAULT_LANGUAGES) if want_signals else None
        prompt = []
        if msg.get("bias"):
            prompt += fw.text_tokens(msg["bias"])
        if msg.get("context"):
            prompt += fw.text_tokens(msg["context"])
        t = time.time()
        # El idioma por tramos. No con un trozo por tramos (`start`) ni con `lang_prior`: ahí manda el tramo.
        units = langs = lang_ms = None
        lang_info = None
        if want_signals and not language and len(allowed) >= 2 and "start" not in msg and not msg.get("lang_prior") and len(audio) > 0:
            state["allowed"] = allowed
            tl = time.time()
            units, langs, shortcut = read_units(audio, allowed)
            lang_ms = int((time.time() - tl) * 1000)
            if shortcut:
                language, lang_info = shortcut          # todos los tramos dicen lo mismo: no hace falta detectar sobre la ventana entera
        r = skywhisper_fast.run_all(fw, audio, language=language, allowed=allowed, prompt_tokens=prompt or None,
                                    lang_prior=msg.get("lang_prior"), weight=float(msg.get("weight") or 1.0))
        if lang_info and not r.get("lang"):
            r["lang"] = lang_info
        groups = None
        if units and not shortcut and any(langs):
            groups = mix_groups(audio, units, langs, r["language"], allowed)
            if groups:
                m = transcribe_groups(fw, audio, groups, prompt)
                r = dict(r, text=m["text"], language=m["language"], segments=m["segments"])
        ms = int((time.time() - t) * 1000)
        out = {"id": rid, "ok": True, "text": r["text"], "language": r["language"], "engine_ms": ms, "load_ms": load_ms,
               "encode_ms": r["encode_ms"], "detect_ms": r["detect_ms"], "decode_ms": r["decode_ms"],
               "bias_tokens": nbias, "bias_truncated": nbias > BIAS_MAX_TOKENS}
        if lang_ms is not None:
            out["language_ms"] = lang_ms                # lo que costó leer el idioma por tramos (F2)
        if groups:
            out["languages"] = r["language"].split("+")
            out["mixed"] = True
        if r["lang_probs"]:
            out["lang_probs"] = {k: round(v, 5) for k, v in r["lang_probs"].items()}
        if want_signals:
            segs = r["segments"]
            out["signals"] = signals_for(msg, audio, segs, r["lang"])
        log("transcribed", engine_ms=ms, enc_ms=r["encode_ms"], samples=len(audio), lang=r["language"] or "none", chars=len(r["text"]),
            signals=int(want_signals), fast=1, ranged=int("start" in msg))
        return out

    def do_transcribe(rid, msg):
        load_ms = load()
        ranged = "start" in msg
        if ranged:
            import skywhisper_fast
            audio = skywhisper_fast.read_range(np, msg["wav"], int(msg["start"]), int(msg["count"]))
        else:
            audio = read_wav(msg["wav"])
        nbias = bias_tokens(msg["bias"]) if msg.get("bias") else 0
        if (ranged or len(audio) <= 480000) and not msg.get("legacy"):
            return do_transcribe_fast(rid, msg, audio, load_ms, nbias)
        kwargs = {"path_or_hf_repo": args.whisper_model, "word_timestamps": False}
        if msg.get("language") and "+" not in str(msg["language"]):
            kwargs["language"] = msg["language"]
        if msg.get("bias"):
            kwargs["initial_prompt"] = msg["bias"]
        want_signals = msg.get("signals", True) is not False
        state["lang"] = None
        if want_signals:
            # La decide la puerta de voz (SpeechGate), no Whisper: sin umbral propio llegan las señales de todos los segmentos.
            kwargs["no_speech_threshold"] = None
            state["allowed"] = tuple(msg.get("languages") or DEFAULT_LANGUAGES)
        else:
            state["allowed"] = None
        t = time.time()
        full = audio                                            # las señales de la puerta de voz se miden sobre lo grabado entero
        audio, cut_s = cut_silent_tail(np, full)                # E1: a Whisper no se le da el silencio final que le hace inventar
        if cut_s:
            log("silent_tail_cut", seconds=round(cut_s, 2))
        audio, boost_db = boost_quiet(np, audio)                # E1b: un dictado grabado bajo se sube a nivel de voz normal
        if boost_db:
            log("quiet_boost", db=round(boost_db, 1))
        r = mlx_whisper.transcribe(audio, **kwargs)
        ms = int((time.time() - t) * 1000)
        r["segments"], tail_dropped = trim_silent_tail(np, audio, r.get("segments", []))
        if tail_dropped:
            r["text"] = "".join(g.get("text", "") for g in r["segments"])
            log("silent_tail_dropped", segments=tail_dropped)
        out = {"id": rid, "ok": True, "text": r["text"].strip(), "language": r.get("language"),
               "engine_ms": ms, "load_ms": load_ms,
               "bias_tokens": nbias, "bias_truncated": nbias > BIAS_MAX_TOKENS}
        if want_signals:
            sig = audio_energy(np, full)
            sig["segments"] = [{"start": round(float(g.get("start", 0.0)), 2), "end": round(float(g.get("end", 0.0)), 2),
                                "no_speech_prob": float("%.6g" % float(g.get("no_speech_prob", 0.0))),
                                "avg_logprob": round(float(g.get("avg_logprob", 0.0)), 4),
                                "compression_ratio": round(float(g.get("compression_ratio", 0.0)), 3)}
                               for g in r.get("segments", [])]
            lg = state["lang"]
            if lg:
                sig.update({"language_prob": round(lg["chosen_p"], 4), "language_top": lg["top"],
                            "language_top_prob": round(lg["top_p"], 4)})
            out["signals"] = sig
        log("transcribed", engine_ms=ms, samples=len(full), lang=r.get("language") or "none", chars=len(r["text"].strip()),
            signals=int(want_signals), fast=0)
        return out

    inbox = queue.Queue()
    cancelled = set()
    cancel_lock = threading.Lock()

    def reader():
        for line in sys.stdin:
            line = line.strip()
            if not line:
                continue
            try:
                msg = json.loads(line)
            except ValueError:
                continue
            if msg.get("op") == "cancel":
                with cancel_lock:
                    cancelled.add(msg.get("target"))
                continue
            inbox.put(msg)
        inbox.put(None)  # entrada cerrada

    if not args.no_watch:
        threading.Thread(target=reader, daemon=True).start()
    else:
        # Sin vigilancia: ni siquiera se sale al cerrarse la entrada (control negativo de las pruebas).
        def reader_forever():
            reader()
            while True:
                time.sleep(3600)
        threading.Thread(target=reader_forever, daemon=True).start()

    while True:
        msg = inbox.get()
        if msg is None:
            log("stdin_closed")
            if args.no_watch:
                continue
            return 0
        rid, op = msg.get("id"), msg.get("op")
        with cancel_lock:
            if rid in cancelled:
                cancelled.discard(rid)
                reply({"id": rid, "ok": False, "error": "cancelled"})
                continue
        try:
            if op == "hello":
                reply({"id": rid, "ok": True, "protocol": PROTOCOL,
                       "models": {"whisper": os.path.basename(args.whisper_model.rstrip("/")), "loaded": state["loaded"],
                                  "clean": os.path.basename(args.clean_model.rstrip("/")) if args.clean_model else None,
                                  "clean_loaded": clean_state["model"] is not None},
                       "versions": {"python": sys.version.split()[0], "mlx": mx.__version__,
                                    "mlx_whisper": getattr(mlx_whisper, "__version__", "0.4.3")},
                       "timing_stub": True})
            elif op == "warm":
                out = {"id": rid, "ok": True, "load_ms": load()}
                if msg.get("clean"):
                    out["clean_load_ms"] = load_clean()
                    if msg.get("instruction"):
                        t = time.time()
                        for lang in (msg.get("languages") or [None]):
                            prefix_entry(str(msg["instruction"]), lang, True, msg.get("fewshot", True) is not False)
                        out["prime_ms"] = int((time.time() - t) * 1000)
                reply(out)
            elif op == "transcribe":
                reply(do_transcribe(rid, msg))
            elif op == "count_tokens":
                reply({"id": rid, "ok": True, "tokens": bias_tokens(str(msg.get("text", ""))), "max": BIAS_MAX_TOKENS})
            elif op == "clean":
                r = do_clean(msg); r["id"] = rid
                reply(r)
            elif op == "shutdown":
                reply({"id": rid, "ok": True})
                return 0
            else:
                reply({"id": rid, "ok": False, "error": "unknown_op"})
        except Exception as e:  # el texto de la excepción puede llevar rutas, no dictados
            log("error", op=op, kind=type(e).__name__)
            reply({"id": rid, "ok": False, "error": type(e).__name__.lower()})


if __name__ == "__main__":
    sys.exit(main())
