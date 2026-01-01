#!/usr/bin/env python3
"""Genera los bancos sintéticos de la puerta de voz (banco de silencios y frases cortas). Nada de audio de nadie: ruido
inventado (con semilla fija, reproducible) y frases inventadas dichas por las voces del sistema (`say`).

  Tests/Fixtures/silencio/  20 WAV de 0,3 a 4 s SIN voz: silencio digital, ruido de sala, zumbido, respiración, clics,
                            fragmentos de sílaba (recortes de 90 a 150 ms) y ruido de teclado.
  Tests/Fixtures/cortas/    20 frases reales de 1,5 a 3 s (es, it) «regrabadas» con ruido de sala (mezcla + reverberación corta
                            + paso bajo) y 8 palabras sueltas de 0,4 a 1 s (sí, vale, ok…: dictados válidos que la puerta no se come).
                            `frases.txt` lleva «nombre|idioma|texto» (el texto que dice cada audio).
Uso: generar_silencio.py <carpeta Tests/Fixtures>      (hace falta numpy; `say` y `afconvert` son del sistema)
"""
import os
import subprocess
import sys
import tempfile
import wave

import numpy as np

SR = 16000
RNG = np.random.default_rng(20261215)


def write_wav(path, x):
    x = np.clip(x, -1.0, 1.0)
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes((x * 32767.0).astype("<i2").tobytes())


def dbfs_to_rms(db):
    return 10.0 ** (db / 20.0)


def scale_rms(x, db):
    r = float(np.sqrt(np.mean(x ** 2))) or 1.0
    return x * (dbfs_to_rms(db) / r)


def colored_noise(n, exponent=1.0):
    """Ruido con densidad 1/f^exponent (0 = blanco, 1 = rosa, 2 = marrón)."""
    spec = np.fft.rfft(RNG.standard_normal(n))
    f = np.maximum(np.arange(len(spec)), 1).astype(np.float64)
    spec = spec / f ** (exponent / 2.0)
    return np.fft.irfft(spec, n)


def room(n, db, exponent=1.0):
    return scale_rms(colored_noise(n, exponent), db)


def hum(n, db):
    t = np.arange(n) / SR
    x = sum(a * np.sin(2 * np.pi * 50 * k * t + RNG.uniform(0, 6.28)) for k, a in ((1, 1.0), (2, 0.5), (3, 0.3), (4, 0.15)))
    return scale_rms(x, db)


def envelope(n, shape):
    t = np.linspace(0, 1, n)
    return shape(t)


def breath(n, db, inhale=True):
    x = colored_noise(n, 0.6)
    # banda 300-2500 Hz aproximada con dos filtros de un polo
    lp = np.zeros(n); a = 0.55
    for i in range(1, n):
        lp[i] = lp[i - 1] + a * (x[i] - lp[i - 1])
    hp = lp - np.convolve(lp, np.ones(64) / 64, mode="same")
    env = envelope(n, (lambda t: np.sin(np.pi * t) ** 2 * (0.4 + 0.6 * t)) if inhale else (lambda t: np.sin(np.pi * t) ** 2 * (1.0 - 0.5 * t)))
    return scale_rms(hp * env, db) * 1.0


def click(n_total, at, peak_db=-12.0, ring_hz=2200.0, ring_ms=6.0):
    x = np.zeros(n_total)
    m = int(SR * ring_ms / 1000)
    t = np.arange(m) / SR
    burst = np.sin(2 * np.pi * ring_hz * t) * np.exp(-t / (ring_ms / 1000 / 3.0))
    burst += 0.5 * RNG.standard_normal(m) * np.exp(-t / (ring_ms / 1000 / 5.0))
    burst = burst / np.max(np.abs(burst)) * dbfs_to_rms(peak_db)
    i = int(at * SR)
    x[i:i + m] += burst[: max(0, min(m, n_total - i))]
    return x


def keyclack(n_total, at, peak_db=-22.0):
    x = click(n_total, at, peak_db, ring_hz=RNG.uniform(1500, 3500), ring_ms=RNG.uniform(10, 25))
    x += click(n_total, at + RNG.uniform(0.05, 0.09), peak_db - 6, ring_hz=RNG.uniform(900, 1800), ring_ms=RNG.uniform(8, 16))
    return x


def say_wav(text, voice, rate=None):
    with tempfile.TemporaryDirectory() as d:
        a, w = os.path.join(d, "a.aiff"), os.path.join(d, "a.wav")
        cmd = ["say", "-v", voice, "-o", a]
        if rate:
            cmd += ["-r", str(rate)]
        subprocess.run(cmd + [text], check=True)
        subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", a, w], check=True)
        with wave.open(w, "rb") as r:
            assert r.getframerate() == SR and r.getnchannels() == 1 and r.getsampwidth() == 2
            x = np.frombuffer(r.readframes(r.getnframes()), dtype="<i2").astype(np.float64) / 32768.0
    return x


def trim_silence(x, db=-45.0, pad=0.04):
    fr = 160
    n = len(x) // fr
    e = np.array([np.sqrt(np.mean(x[i * fr:(i + 1) * fr] ** 2)) for i in range(n)])
    idx = np.where(20 * np.log10(e + 1e-9) > db)[0]
    if len(idx) == 0:
        return x
    a, b = max(0, idx[0] * fr - int(pad * SR)), min(len(x), (idx[-1] + 1) * fr + int(pad * SR))
    return x[a:b]


def re_record(voice, lead, tail, voice_rms_db, noise_db):
    """Simula la regrabación en sala: voz a un nivel de micrófono normal + reverberación corta + paso bajo + ruido de sala."""
    n = len(voice) + int((lead + tail) * SR)
    v = np.zeros(n); v[int(lead * SR):int(lead * SR) + len(voice)] = scale_rms(voice, voice_rms_db)
    ir_n = int(0.12 * SR)
    ir = np.exp(-np.arange(ir_n) / (0.03 * SR)) * RNG.standard_normal(ir_n) * 0.15
    ir[0] = 1.0
    v = np.convolve(v, ir)[:n]
    lp = np.zeros(n)
    for i in range(1, n):
        lp[i] = lp[i - 1] + 0.8 * (v[i] - lp[i - 1])
    return lp + room(n, noise_db, 1.0) + 0.3 * hum(n, noise_db - 6)


FRASES = [
    ("es-01", "es", "Mónica", "Nos vemos mañana a las diez."),
    ("es-02", "es", "Paulina", "Mándame el archivo por correo."),
    ("es-03", "es", "Eddy (Español (España))", "Necesito revisar el presupuesto."),
    ("es-04", "es", "Flo (Español (México))", "Llego a casa en diez minutos."),
    ("es-05", "es", "Mónica", "Ya terminé la primera parte."),
    ("es-06", "es", "Paulina", "Reserva una mesa para cuatro."),
    ("es-07", "es", "Reed (Español (España))", "El pedido sale esta tarde."),
    ("es-08", "es", "Mónica", "Confirma la reunión del jueves."),
    ("es-09", "es", "Paulina", "Voy a llamar al cliente ahora."),
    ("es-10", "es", "Eddy (Español (México))", "Guarda una copia en la carpeta."),
    ("es-11", "es", "Flo (Español (España))", "Cambia el título de la presentación."),
    ("es-12", "es", "Mónica", "No encuentro las llaves del coche."),
    ("it-01", "it", "Alice", "Ci vediamo domani mattina alle nove."),
    ("it-02", "it", "Eddy (Italiano (Italia))", "Mandami il documento per favore."),
    ("it-03", "it", "Flo (Italiano (Italia))", "Ho quasi finito il lavoro."),
    ("it-04", "it", "Alice", "Prenota un tavolo per stasera."),
    ("it-05", "it", "Alice", "Arrivo tra dieci minuti."),
    ("it-06", "it", "Eddy (Italiano (Italia))", "Devo chiamare il cliente."),
    ("it-07", "it", "Alice", "Controlla il preventivo di oggi."),
    ("it-08", "it", "Eddy (Italiano (Italia))", "Non trovo le chiavi di casa."),
]
PALABRAS = [
    ("palabra-si", "es", "Mónica", "Sí."),
    ("palabra-vale", "es", "Paulina", "Vale."),
    ("palabra-ok", "es", "Eddy (Español (España))", "Ok."),
    ("palabra-claro", "es", "Mónica", "Claro."),
    ("palabra-perfecto", "es", "Paulina", "Perfecto."),
    ("palabra-gracias", "es", "Flo (Español (México))", "Gracias."),
    ("palabra-si-it", "it", "Alice", "Sì."),
    ("palabra-va-bene", "it", "Alice", "Va bene."),
    ("palabra-thank-you", "en", "Eddy (Inglés (EE. UU.))", "Thank you."),
]


def build_cortas(out):
    os.makedirs(out, exist_ok=True)
    rows = []
    for i, (name, lang, voice, text) in enumerate(FRASES + PALABRAS):
        v = trim_silence(say_wav(text, voice, rate=190 if name.startswith("palabra") else 200))
        lead, tail = (0.18, 0.12) if name.startswith("palabra") else (0.22, 0.2)
        x = re_record(v, lead, tail, voice_rms_db=-23.0 - (i % 4) * 2.0, noise_db=-54.0 + (i % 5) * 2.0)
        peak = np.max(np.abs(x))
        if peak > 0.9:
            x = x * (0.9 / peak)
        write_wav(os.path.join(out, name + ".wav"), x)
        rows.append("%s|%s|%s" % (name, lang, text))
        print("%-18s %5.2f s" % (name, len(x) / SR))
    with open(os.path.join(out, "frases.txt"), "w", encoding="utf-8") as f:
        f.write("# nombre|idioma|texto dicho (frases inventadas, voz del sistema; las palabras sueltas son el control de «sí/vale/ok»)\n")
        f.write("\n".join(rows) + "\n")


def build_silencio(out):
    os.makedirs(out, exist_ok=True)
    items = []

    def add(name, x):
        items.append((name, x))

    def n(sec):
        return int(sec * SR)

    add("s01-digital-0.3", np.zeros(n(0.3)))
    add("s02-digital-1.5", np.zeros(n(1.5)))
    add("s03-sala-0.5", room(n(0.5), -58))
    add("s04-sala-1.0", room(n(1.0), -52))
    add("s05-sala-2.0", room(n(2.0), -48))
    add("s06-sala-ruidosa-4.0", room(n(4.0), -44))
    add("s07-zumbido-1.2", hum(n(1.2), -45) + room(n(1.2), -52))
    add("s08-ventilador-3.0", room(n(3.0), -40, 2.0))
    add("s09-respiracion-1.0", breath(n(1.0), -46, True) + room(n(1.0), -55))
    add("s10-respiracion-1.8", breath(n(1.8), -42, False) + room(n(1.8), -55))
    add("s11-respiracion-0.7", breath(n(0.7), -40, True) + room(n(0.7), -55))
    add("s12-clic-0.3", click(n(0.3), 0.1) + room(n(0.3), -56))
    add("s13-doble-clic-1.0", click(n(1.0), 0.3) + click(n(1.0), 0.45, -15) + room(n(1.0), -54))
    add("s14-clic-raton-2.0", click(n(2.0), 0.8, -10, 1500, 4) + room(n(2.0), -52))
    # fragmentos de sílaba: el arranque recortado de una palabra (no una palabra entera)
    a = say_wav("ah", "Mónica"); a = trim_silence(a)[: n(0.12)]
    add("s15-silaba-0.5", np.concatenate([room(n(0.2), -55), scale_rms(a, -26), room(n(0.2), -55)]))
    b = say_wav("no", "Paulina"); b = trim_silence(b)[: n(0.15)]
    add("s16-silaba-0.8", np.concatenate([room(n(0.3), -55), scale_rms(b, -26), room(n(0.35), -55)]))
    c = say_wav("pa", "Alice"); c = trim_silence(c)[: n(0.09)]
    add("s17-silaba-0.4", np.concatenate([room(n(0.15), -55), scale_rms(c, -27), room(n(0.16), -55)]))
    k1 = sum(keyclack(n(2.0), t) for t in np.cumsum(RNG.uniform(0.15, 0.3, 8)) if t < 1.8)
    add("s18-teclado-2.0", k1 + room(n(2.0), -54))
    k2 = sum(keyclack(n(3.5), t) for t in np.cumsum(RNG.uniform(0.1, 0.28, 16)) if t < 3.3)
    add("s19-teclado-3.5", k2 + room(n(3.5), -52))
    k3 = sum(keyclack(n(4.0), t, -15) for t in np.cumsum(RNG.uniform(0.12, 0.3, 16)) if t < 3.8)
    add("s20-teclado-fuerte-4.0", k3 + room(n(4.0), -50))
    assert len(items) == 20
    for name, x in items:
        write_wav(os.path.join(out, name + ".wav"), x)
        print("%-24s %5.2f s" % (name, len(x) / SR))


if __name__ == "__main__":
    base = sys.argv[1] if len(sys.argv) > 1 else "Tests/Fixtures"
    build_silencio(os.path.join(base, "silencio"))
    build_cortas(os.path.join(base, "cortas"))
