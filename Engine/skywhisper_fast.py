"""Una sola pasada de Whisper por ventana, con contexto y sin repetir el codificador (ayudante del motor de SkyWhisper).

`mlx_whisper.transcribe` hace, por cada ventana de 30 s: (1) codifica el audio para DETECTAR el idioma y (2) lo vuelve a codificar para
DECODIFICAR, y cada reintento por temperatura lo codifica una vez más. El codificador es lo más caro (medido en el Air: ≈ 1,0 s por
ventana; mini ≈ 0,25-0,35 s). Aquí se codifica UNA vez, se detecta el idioma (acotado a los permitidos) y se decodifica sobre esas mismas
características, con los mismos umbrales de reintento que `mlx_whisper`. El texto sale igual que el de `transcribe` para una ventana
(se comprueba en `Tests/Engine/test_fast.py` y en el banco de exactitud).

Sirve a dos operaciones del ayudante: `transcribe` de un archivo entero de hasta 30 s y `transcribe` de un TRAMO del archivo vivo (`start`,
`count`, en muestras) con el texto ya dicho como contexto (`context`), que es lo que permite transcribir mientras se habla.
"""
import time

CHUNK_SAMPLES = 480000        # 30 s a 16 kHz
TEMPERATURES = (0.0, 0.2, 0.4, 0.6, 0.8, 1.0)
COMPRESSION_RATIO_THRESHOLD = 2.4
LOGPROB_THRESHOLD = -1.0
PROMPT_TOKENS_MAX = 223       # n_ctx // 2 - 1 del modelo: lo que cabe de texto previo; recorta por DELANTE (decoding.py:502)


class FastWindow:
    """Transcribe ventanas de hasta 30 s con el modelo ya cargado (`model`)."""

    def __init__(self, mx, np, mlx_whisper_modules, model, detect=None):
        self.mx, self.np, self.model = mx, np, model
        # `detect`: la detección de idioma ORIGINAL del modelo (el ayudante parchea `model.detect_language` para el camino de antes y lo acota él mismo).
        self.detect = detect or model.detect_language
        self.audio_mod, self.dec_mod, self.tok_mod = mlx_whisper_modules
        self.tokenizer = None
        self.lang_tokenizer = {}

    def _tokenizer(self, language):
        t = self.lang_tokenizer.get(language)
        if t is None:
            t = self.tok_mod.get_tokenizer(self.model.is_multilingual, num_languages=self.model.num_languages,
                                           language=language, task="transcribe")
            self.lang_tokenizer[language] = t
        return t

    def text_tokens(self, text):
        """Tokens del texto como contexto (mismo codificador que el modelo)."""
        if self.tokenizer is None:
            self.tokenizer = self.tok_mod.get_tokenizer(True, num_languages=100)
        return self.tokenizer.encode(" " + text.strip()) if text and text.strip() else []

    def encode(self, audio, seek=0):
        """Características del codificador de `audio` (≤ 30 s, float32), con el mismo relleno que `mlx_whisper.transcribe`:
        el espectrograma se rellena con ceros (en el espectrograma, no en el audio) hasta 3000 tramas."""
        mx, a = self.mx, self.audio_mod
        mel = a.log_mel_spectrogram(audio, n_mels=self.model.dims.n_mels, padding=a.N_SAMPLES)
        content = mel.shape[-2] - a.N_FRAMES
        seg = a.pad_or_trim(mel[seek: seek + min(a.N_FRAMES, content - seek)], a.N_FRAMES, axis=-2).astype(mx.float16)
        feats = self.model.encoder(seg[None])
        mx.eval(feats)
        return feats[0]

    def run(self, audio, *, language=None, allowed=None, prompt_tokens=None, lang_prior=None, weight=1.0):
        """Una ventana: devuelve {text, language, tokens, avg_logprob, no_speech_prob, compression_ratio, temperature, lang, lang_probs,
        encode_ms, detect_ms, decode_ms}. `language=None` detecta entre `allowed` (si es None, entre todos). `lang_prior` ({idioma: suma de
        log-probabilidades ponderadas} de los trozos anteriores del mismo dictado) se suma a la detección de ESTE trozo: un trozo corto que
        se confunde de idioma no arrastra al resto, y los siguientes lo corrigen. `weight` pondera esta detección (segundos con voz)."""
        import math
        t0 = time.time()
        feats = self.encode(audio, 0)
        t1 = time.time()
        lang_info, lang_probs = None, None
        if language is None:
            _, probs = self.detect(feats)       # sobre las características ya codificadas: no vuelve a codificar
            top = max(probs, key=probs.get)
            if allowed:
                keep = {k: v for k, v in probs.items() if k in allowed}
                tot = sum(keep.values()) or 1.0
                keep = {k: v / tot for k, v in keep.items()}
            else:
                keep = probs
            lang_probs = keep
            score = {k: (lang_prior or {}).get(k, 0.0) + weight * math.log(max(v, 1e-6)) for k, v in keep.items()}
            language = max(score, key=score.get)
            lang_info = {"top": top, "top_p": probs[top], "chosen_p": keep[language]}
        t2 = time.time()
        res = self._decode(feats, language, prompt_tokens)
        t3 = time.time()
        res.update({"language": language, "lang": lang_info, "lang_probs": lang_probs, "encode_ms": int((t1 - t0) * 1000),
                    "detect_ms": int((t2 - t1) * 1000), "decode_ms": int((t3 - t2) * 1000)})
        return res

    def _decode(self, feats, language, prompt_tokens):
        D = self.dec_mod
        prompt = list(prompt_tokens[-PROMPT_TOKENS_MAX:]) if prompt_tokens else None
        result = None
        for t in TEMPERATURES:
            options = D.DecodingOptions(language=language, temperature=t, prompt=prompt or None)
            result = self.model.decode(feats, options)
            if result.compression_ratio > COMPRESSION_RATIO_THRESHOLD or result.avg_logprob < LOGPROB_THRESHOLD:
                continue
            break
        tokenizer = self._tokenizer(language)
        tokens = list(result.tokens)
        text = tokenizer.decode([x for x in tokens if x < tokenizer.eot]).strip()
        return {"text": text, "tokens": tokens, "avg_logprob": float(result.avg_logprob),
                "no_speech_prob": float(result.no_speech_prob), "compression_ratio": float(result.compression_ratio),
                "temperature": float(result.temperature)}


def encode_short(fw, audio, ctx):
    """EXPERIMENTAL: codifica solo `ctx` posiciones (ctx·20 ms de audio) en vez de 1500. Ver el informe: se descartó si baja la exactitud."""
    mx, a, m = fw.mx, fw.audio_mod, fw.model
    mel = a.log_mel_spectrogram(audio, n_mels=m.dims.n_mels, padding=a.N_SAMPLES)
    content = mel.shape[-2] - a.N_FRAMES
    seg = a.pad_or_trim(mel[: min(2 * ctx, content)], 2 * ctx, axis=-2).astype(mx.float16)
    enc = m.encoder
    import mlx.nn as nn
    x = nn.gelu(enc.conv1(seg[None]))
    x = nn.gelu(enc.conv2(x))
    x = x + enc._positional_embedding[:ctx]
    for b in enc.blocks:
        x, _, _ = b(x)
    x = enc.ln_post(x)
    mx.eval(x)
    return x[0]


def segments_from_tokens(tokens, tokenizer, offset_s, dur_s, stats):
    """Segmentos (inicio, fin y las medidas de la ventana) a partir de las marcas de tiempo que emite Whisper; sin marcas, uno solo.
    Es lo que `mlx_whisper.transcribe` devuelve como `segments` para una ventana (todos comparten avg_logprob, no_speech_prob…)."""
    tb = tokenizer.timestamp_begin
    segs, cur_start, has_text = [], None, False
    for tok in tokens:
        if tok >= tb:
            t = (tok - tb) * 0.02
            if cur_start is None:
                cur_start = t
            elif has_text:
                segs.append((cur_start, t)); cur_start, has_text = t, False
            else:
                cur_start = t
        else:
            has_text = True
    if not segs:
        segs = [(0.0, dur_s)]
    return [{"start": round(offset_s + a, 2), "end": round(offset_s + b, 2), **stats} for a, b in segs]


def read_range(np, path, start, count):
    """`count` muestras (int16 → float32) desde la muestra `start` de un WAV de SkyWhisper (cabecera canónica de 44 bytes, que la app refresca cada
    segundo: aquí no se usa, se lee por posición). Funciona con el archivo todavía abierto por la grabación."""
    with open(path, "rb") as f:
        head = f.read(44)
        if len(head) < 44 or head[:4] != b"RIFF" or head[36:40] != b"data":
            raise ValueError("wav_format")
        f.seek(44 + 2 * start)
        raw = f.read(2 * count)
    return np.frombuffer(raw[: len(raw) // 2 * 2], dtype=np.int16).astype(np.float32) / 32768.0


def run_all(fw, audio, *, language=None, allowed=None, prompt_tokens=None, lang_prior=None, weight=1.0):
    """Como `FastWindow.run`, pero con el bucle de ventanas de `mlx_whisper.transcribe`: si Whisper cierra una ventana ANTES de acabar el audio
    (acaba en mitad de un segmento sin marca de cierre), lo que queda se decodifica desde la última marca de tiempo, con el texto ya sacado como
    contexto; no se tira. Sin esto se perdía el final de dictados reales de 16 a 22 s (medido en la mini con 60 dictados largos del usuario).
    Mismas reglas que `mlx_whisper.transcribe` (segmentos por marcas, `seek`, condición sobre el texto previo salvo temperatura > 0,5)."""
    a = fw.audio_mod
    mx, np = fw.mx, fw.np
    mel_frames = len(audio) // a.HOP_LENGTH
    tb = None
    seek = 0
    first = fw.run(audio, language=language, allowed=allowed, prompt_tokens=prompt_tokens, lang_prior=lang_prior, weight=weight)
    lang = first["language"]
    tok = fw._tokenizer(lang)
    tb = tok.timestamp_begin
    all_tokens = list(prompt_tokens or [])
    reset_since = 0
    n_init = len(all_tokens)
    segs, out_tokens = [], []
    stats_first = first
    enc_ms, dec_ms = first["encode_ms"], first["decode_ms"]
    res = first
    windows = 0
    while True:
        windows += 1
        toks = np.array(res["tokens"])
        size = min(a.N_FRAMES, mel_frames - seek)
        stats = {"no_speech_prob": float("%.6g" % res["no_speech_prob"]), "avg_logprob": round(res["avg_logprob"], 4),
                 "compression_ratio": round(res["compression_ratio"], 3)}
        offset = seek * a.HOP_LENGTH / a.SAMPLE_RATE
        ts = toks >= tb
        single_end = ts[-2:].tolist() == [False, True] if len(toks) else False
        consecutive = (np.where(np.logical_and(ts[:-1], ts[1:]))[0] + 1) if len(toks) > 1 else np.array([], dtype=int)
        kept = []
        previous = seek
        if len(consecutive) > 0:
            slices = consecutive.tolist()
            if single_end:
                slices.append(len(toks))
            last = 0
            for cs in slices:
                sl = toks[last:cs]
                kept.append(sl.tolist())
                segs.append({"start": round(offset + (int(sl[0]) - tb) * 0.02, 2), "end": round(offset + (int(sl[-1]) - tb) * 0.02, 2), **stats})
                last = cs
            if single_end:
                seek += size
            else:
                seek += (int(toks[last - 1]) - tb) * 2
        else:
            dur = size * a.HOP_LENGTH / a.SAMPLE_RATE
            stamps = toks[ts.nonzero()[0]] if len(toks) else []
            if len(stamps) > 0 and int(stamps[-1]) != tb:
                dur = (int(stamps[-1]) - tb) * 0.02
            kept.append(toks.tolist())
            segs.append({"start": round(offset, 2), "end": round(offset + dur, 2), **stats})
            seek += size
        if seek <= previous:
            seek = previous + size                      # sin avance no se vuelve a pedir lo mismo
        for k in kept:
            all_tokens.extend(k); out_tokens.extend(k)
        if res["temperature"] > 0.5:
            reset_since = len(all_tokens)
        if seek >= mel_frames:
            break
        feats = fw.encode(audio, seek)
        res = fw._decode(feats, lang, all_tokens[reset_since:] or None)
        enc_ms += 0
    text = tok.decode([t for t in out_tokens if t < tok.eot]).strip()
    worst = min((first,), key=lambda r: r["avg_logprob"])
    out = dict(first)
    out.update({"text": text, "tokens": out_tokens, "segments": segs, "windows": windows})
    return out
