"""Pruebas del ayudante por tramos y de la vía rápida (Engine/skywhisper_fast.py y las operaciones nuevas de `transcribe`).
Corre con el Python del entorno del ayudante: `scripts/engine/probar-motor.sh`. Las que necesitan el modelo se saltan si no está
(`SW_DATOS`/Models/whisper-large-v3-turbo); las otras son puras."""
import importlib.util
import json
import os
import subprocess
import sys
import tempfile
import unittest
import wave

import numpy as np

AQUI = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.abspath(os.path.join(AQUI, "..", ".."))
DEV = os.path.expanduser(os.environ.get("SW_DATOS", "~/Library/Application Support/SkyWhisper-dev"))
MODELO = os.path.join(DEV, "Models", "whisper-large-v3-turbo")
FRASE = os.path.join(RAIZ, "Tests", "Fixtures", "cortas", "es-03.wav")     # «Necesito revisar el presupuesto.» (voz del sistema)


def cargar(nombre):
    spec = importlib.util.spec_from_file_location(nombre, os.path.join(RAIZ, "Engine", nombre + ".py"))
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
    return m


def escribir_wav(path, pcm, cabecera_bytes=None):
    """WAV de SkyWhisper (cabecera canónica de 44 bytes); `cabecera_bytes` simula la cabecera aún sin refrescar de una grabación en curso."""
    n = len(pcm) * 2 if cabecera_bytes is None else cabecera_bytes
    h = b"RIFF" + (36 + n).to_bytes(4, "little") + b"WAVEfmt " + (16).to_bytes(4, "little") + (1).to_bytes(2, "little") + (1).to_bytes(2, "little") \
        + (16000).to_bytes(4, "little") + (32000).to_bytes(4, "little") + (2).to_bytes(2, "little") + (16).to_bytes(2, "little") + b"data" + n.to_bytes(4, "little")
    with open(path, "wb") as f:
        f.write(h); f.write(pcm.astype("<i2").tobytes())


class FakeTok:
    timestamp_begin = 1000


class Tramos(unittest.TestCase):
    def test_read_range_lee_por_posicion_aunque_la_cabecera_no_este_al_dia(self):
        fast = cargar("skywhisper_fast")
        pcm = (np.arange(16000) % 20000).astype(np.int16)
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "output.wav")
            escribir_wav(p, pcm, cabecera_bytes=0)              # grabación en curso: la cabecera dice 0 bytes
            x = fast.read_range(np, p, 100, 50)
            self.assertEqual(len(x), 50)
            np.testing.assert_allclose(x, pcm[100:150].astype(np.float32) / 32768.0)
            # control −: pedir más de lo que hay devuelve solo lo que hay, no inventa
            self.assertEqual(len(fast.read_range(np, p, 15990, 100)), 10)

    def test_read_range_rechaza_lo_que_no_es_un_wav_nuestro(self):
        fast = cargar("skywhisper_fast")
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "x.wav")
            with open(p, "wb") as f:
                f.write(b"no soy un wav" * 10)
            with self.assertRaises(ValueError):
                fast.read_range(np, p, 0, 10)

    def test_segmentos_salen_de_las_marcas_de_tiempo(self):
        fast = cargar("skywhisper_fast")
        tb = FakeTok.timestamp_begin
        stats = {"no_speech_prob": 0.0, "avg_logprob": -0.2, "compression_ratio": 1.1}
        # <|0.00|> hola <|1.00|><|1.00|> adios <|2.50|>
        toks = [tb + 0, 5, 6, tb + 50, tb + 50, 7, tb + 125]
        segs = fast.segments_from_tokens(toks, FakeTok, 10.0, 3.0, stats)
        self.assertEqual([(s["start"], s["end"]) for s in segs], [(10.0, 11.0), (11.0, 12.5)])
        self.assertTrue(all(s["avg_logprob"] == -0.2 for s in segs))
        # sin marcas: un solo segmento con toda la duración
        self.assertEqual([(s["start"], s["end"]) for s in fast.segments_from_tokens([5, 6], FakeTok, 0.0, 3.0, stats)], [(0.0, 3.0)])


@unittest.skipUnless(os.path.isdir(MODELO), "falta el modelo de voz")
@unittest.skipUnless(os.path.isfile(FRASE), "falta es-03.wav: se genera con scripts/banco/generar-audios.sh")
class MotorReal(unittest.TestCase):
    """El ayudante de verdad, por su protocolo de líneas de JSON (como lo lanza EngineClient, sin el sandbox)."""

    @classmethod
    def setUpClass(cls):
        py = os.path.join(DEV, "engine", "venv", "bin", "python")
        cls.p = subprocess.Popen([py, "-I", "-B", os.path.join(RAIZ, "Engine", "skywhisper_engine.py"), "--whisper-model", MODELO],
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1, env={"PATH": "/usr/bin:/bin", "HF_HUB_OFFLINE": "1"})
        cls.n = 0
        cls.ask({"op": "warm"})

    @classmethod
    def tearDownClass(cls):
        try:
            cls.ask({"op": "shutdown"})
        except Exception:
            cls.p.kill()

    @classmethod
    def ask(cls, msg):
        cls.n += 1; msg = dict(msg, id=cls.n)
        cls.p.stdin.write(json.dumps(msg) + "\n"); cls.p.stdin.flush()
        return json.loads(cls.p.stdout.readline())

    def test_via_rapida_da_el_mismo_texto_que_el_camino_de_antes(self):
        nuevo = self.ask({"op": "transcribe", "wav": FRASE})
        viejo = self.ask({"op": "transcribe", "wav": FRASE, "legacy": True})
        self.assertTrue(nuevo["ok"] and viejo["ok"])
        self.assertEqual(nuevo["text"], viejo["text"])
        self.assertEqual(nuevo["language"], viejo["language"])
        self.assertIn("encode_ms", nuevo); self.assertNotIn("encode_ms", viejo)       # control: una es la vía rápida y la otra no
        self.assertGreater(nuevo["signals"]["voiced_s"], 0.5)
        self.assertTrue(nuevo["signals"]["segments"])

    def test_tramo_de_un_archivo_con_la_cabecera_sin_refrescar(self):
        with wave.open(FRASE) as w:
            pcm = np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16)
        with tempfile.TemporaryDirectory() as d:
            p = os.path.join(d, "output.wav")
            escribir_wav(p, pcm, cabecera_bytes=0)
            entero = self.ask({"op": "transcribe", "wav": FRASE})
            tramo = self.ask({"op": "transcribe", "wav": p, "start": 0, "count": len(pcm)})
            self.assertTrue(tramo["ok"], tramo)
            self.assertEqual(tramo["text"], entero["text"])
            self.assertAlmostEqual(tramo["signals"]["duration_s"], len(pcm) / 16000, places=2)
            # el tramo de en medio no es el archivo entero (control −: el audio sí se recorta)
            mitad = self.ask({"op": "transcribe", "wav": p, "start": len(pcm) // 2, "count": len(pcm) // 2})
            self.assertAlmostEqual(mitad["signals"]["duration_s"], len(pcm) // 2 / 16000, places=2)

    def test_el_prior_de_idioma_pesa_en_la_decision(self):
        sin = self.ask({"op": "transcribe", "wav": FRASE, "start": 0, "count": 40000})
        self.assertEqual(sin["language"], "es")
        self.assertIn("es", sin["lang_probs"])
        con = self.ask({"op": "transcribe", "wav": FRASE, "start": 0, "count": 40000, "lang_prior": {"it": 1000.0}, "weight": 1.0})
        self.assertEqual(con["language"], "it")                                        # control +: un voto enorme de los trozos anteriores gana
        fijo = self.ask({"op": "transcribe", "wav": FRASE, "start": 0, "count": 40000, "language": "es", "lang_prior": {"it": 1000.0}})
        self.assertEqual(fijo["language"], "es")                                       # con el idioma fijado en Ajustes no se vota

    def test_el_contexto_viaja_y_no_rompe(self):
        r = self.ask({"op": "transcribe", "wav": FRASE, "start": 0, "count": 40000, "context": "Hola, buenos días. Vamos con el informe."})
        self.assertTrue(r["ok"], r)
        self.assertIn("presupuesto", r["text"].lower())


if __name__ == "__main__":
    unittest.main(verbosity=2)
