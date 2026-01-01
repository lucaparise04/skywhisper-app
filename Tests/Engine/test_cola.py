"""El «Gracias.» que Whisper inventa al final de un dictado de más de 30 s. Se quita por **evidencia acústica** (un final sin voz),
no por la palabra: un «muchas gracias» dicho de verdad se conserva. Corre con `scripts/engine/probar-motor.sh`. La parte con el modelo se salta si no está."""
import os
import sys
import unittest
import wave

import numpy as np

import importlib.util
import json
import shutil
import subprocess
import tempfile

AQUI = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.abspath(os.path.join(AQUI, "..", ".."))
DEV = os.path.expanduser(os.environ.get("SW_DATOS", "~/Library/Application Support/SkyWhisper-dev"))
MODELO = os.path.join(DEV, "Models", "whisper-large-v3-turbo")


def cargar(nombre):
    spec = importlib.util.spec_from_file_location(nombre, os.path.join(RAIZ, "Engine", nombre + ".py"))
    m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)
    return m


def escribir_wav(path, datos):
    with wave.open(path, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(16000); w.writeframes(datos.astype("<i2").tobytes())


TEXTO = ("Necesito que revises el contrato con el proveedor antes del viernes. Hay tres puntos que me preocupan: la cláusula de renovación automática, "
         "el plazo de pago a sesenta días y la penalización por entrega tardía. Habla con el equipo legal y pídeles que propongan una redacción más clara. "
         "Además, quiero que prepares un resumen de una página con las diferencias entre la versión anterior y la nueva. Si el proveedor no acepta cambiar el plazo "
         "de pago, tendremos que buscar una alternativa y comparar al menos dos presupuestos más. Recuerda incluir los costes de transporte y de almacenamiento. "
         "También conviene revisar el calendario de entregas del próximo trimestre, porque algunas fechas se solapan con las vacaciones del personal. "
         "Cuando tengas el borrador, envíamelo y lo comentamos el lunes por la mañana en la reunión del equipo. ")


def voz(texto, d, nombre, voice):
    """Habla `texto` con la voz del sistema `voice` a un WAV de 16 kHz; devuelve las muestras. Sintético: ningún dato del usuario."""
    aiff, wav = os.path.join(d, nombre + ".aiff"), os.path.join(d, nombre + ".wav")
    subprocess.run(["say", "-v", voice, "-o", aiff, texto], check=True)
    subprocess.run(["afconvert", "-f", "WAVE", "-d", "LEI16@16000", "-c", "1", aiff, wav], check=True)
    with wave.open(wav) as w:
        return np.frombuffer(w.readframes(w.getnframes()), dtype=np.int16)


NIVEL_CUERPO_DBFS = -13.0   # p95 al que se deja la voz de prueba antes de atenuarla: dentro de lo que miden las voces del sistema (−11,7 a −15,6 según la Mac)


def p95_dbfs(audio):
    """p95 de las tramas de 20 ms, en dBFS, de un audio en escala de int16 (como lo mide el motor tras dividir entre 32768)."""
    k = len(audio) // 320
    x = audio[: k * 320].astype(np.float64).reshape(k, 320) / 32768.0
    return float(np.percentile(20 * np.log10(np.maximum(np.sqrt(np.mean(x ** 2, axis=1)), 1e-9)), 95))


def nivelado(audio, p95_db=NIVEL_CUERPO_DBFS):
    """Deja el p95 del audio en `p95_db`: la voz de `say` sale unos dB más baja en la mini que en el Air, y «−30 dB» tiene que significar lo mismo en las dos."""
    return np.clip(audio * 10 ** ((p95_db - p95_dbfs(audio)) / 20.0), -32768, 32767).astype(np.float32)


class ColaSinVoz(unittest.TestCase):
    def setUp(self):
        self.eng = cargar("skywhisper_engine")

    def seg(self, a, b, texto):
        return {"start": a, "end": b, "text": texto}

    def test_quita_los_segmentos_finales_sin_voz(self):
        audio = np.concatenate([(0.3 * np.sin(np.arange(16000 * 3) * 0.1)).astype(np.float32), np.zeros(16000 * 4, dtype=np.float32)])
        segs = [self.seg(0, 3, " Hola."), self.seg(3.2, 4.2, " Gracias."), self.seg(4.2, 5.2, " Gracias."), self.seg(6.5, 9.0, " Gracias.")]
        kept, n = self.eng.trim_silent_tail(np, audio, segs)
        self.assertEqual((len(kept), n), (1, 3))                      # el último empieza más allá del audio: también cae

    def test_conserva_un_gracias_con_voz_y_no_se_guia_por_la_palabra(self):
        voz = (0.3 * np.sin(np.arange(16000 * 3) * 0.1)).astype(np.float32)
        audio = np.concatenate([voz, np.zeros(16000, dtype=np.float32), voz])
        segs = [self.seg(0, 3, " Hola."), self.seg(4, 7, " Muchas gracias.")]
        kept, n = self.eng.trim_silent_tail(np, audio, segs)
        self.assertEqual((len(kept), n), (2, 0))                      # control +: con voz, se queda
        kept, n = self.eng.trim_silent_tail(np, audio, [self.seg(0, 3, " Hola."), self.seg(3.2, 3.9, " Hasta luego.")])
        self.assertEqual(n, 1, "control −: sin voz cae sea cual sea la palabra (no hay lista de frases)")

    def test_un_dictado_en_voz_baja_no_pierde_su_final(self):
        baja = (0.004 * np.sin(np.arange(16000 * 6) * 0.1)).astype(np.float32)           # ~ -52 dBFS: por debajo del umbral fijo, pero es su voz
        audio = np.concatenate([baja, np.zeros(16000 * 3, dtype=np.float32)])
        kept, n = self.eng.trim_silent_tail(np, audio, [self.seg(0, 3, " Hola."), self.seg(3.2, 6, " Muchas gracias."), self.seg(6.5, 8, " Gracias.")])
        self.assertEqual([g["text"] for g in kept], [" Hola.", " Muchas gracias."])    # cae el inventado; el dicho en voz baja se queda

    def test_una_ultima_frase_real_dicha_muy_bajo_se_conserva(self):
        """Cuerpo fuerte (p95 ≈ −14 dBFS) y última frase real a −28 y −30 dB por debajo: el umbral es relativo a la voz del propio dictado y no se corta en −40."""
        t = np.arange(16000 * 6) * 0.1
        cuerpo = (0.4 * np.sin(t) * (0.6 + 0.4 * np.sin(np.arange(16000 * 6) * 0.0007))).astype(np.float32)
        for baja in (-22, -28, -30, -34):
            frase = (cuerpo[: 16000 * 2] * 10 ** (baja / 20.0)).astype(np.float32)
            audio = np.concatenate([cuerpo, np.zeros(8000, dtype=np.float32), frase, np.zeros(16000 * 3, dtype=np.float32)])
            segs = [self.seg(0, 6, " Hola."), self.seg(6.6, 8.6, " Hablamos el lunes."), self.seg(9, 12, " Gracias.")]
            kept, n = self.eng.trim_silent_tail(np, audio, segs)
            self.assertEqual([g["text"] for g in kept], [" Hola.", " Hablamos el lunes."], f"frase final a {baja} dB: se conserva y cae solo el inventado")

    def test_el_ruido_de_fondo_no_cuenta_como_voz(self):
        """Control −: con el umbral más bajo, un final con solo ruido de sala (−62 dBFS) bajo un cuerpo fuerte sigue sin contar como voz."""
        rng = np.random.default_rng(1)
        cuerpo = (0.4 * np.sin(np.arange(16000 * 6) * 0.1)).astype(np.float32)
        ruido = (rng.standard_normal(16000 * 4) * 10 ** (-62 / 20.0)).astype(np.float32)
        kept, n = self.eng.trim_silent_tail(np, np.concatenate([cuerpo, ruido]), [self.seg(0, 6, " Hola."), self.seg(6.5, 9, " Gracias.")])
        self.assertEqual((len(kept), n), (1, 1))

    def test_nunca_deja_sin_nada(self):
        audio = np.zeros(16000 * 5, dtype=np.float32)
        kept, n = self.eng.trim_silent_tail(np, audio, [self.seg(0, 5, " Gracias.")])
        self.assertEqual((len(kept), n), (1, 0))                      # lo que quede lo decide la puerta de voz, no este recorte
        kept, n = self.eng.trim_silent_tail(np, audio, [self.seg(0, 2, " Hola."), self.seg(2, 5, " Gracias.")])
        self.assertEqual((len(kept), n), (1, 1), "con todo en silencio queda el primero, nunca una lista vacía")


class CorteDelSilencioFinal(unittest.TestCase):
    """El audio se corta tras la última voz ANTES de transcribir, para que Whisper no invente sobre el silencio."""

    def setUp(self):
        self.eng = cargar("skywhisper_engine")

    @staticmethod
    def cuerpo(seg=6, nivel=0.4):
        return (nivel * np.sin(np.arange(16000 * seg) * 0.1) * (0.6 + 0.4 * np.sin(np.arange(16000 * seg) * 0.0007))).astype(np.float32)

    def test_corta_la_cola_de_silencio_y_deja_un_margen(self):
        c = self.cuerpo(); audio = np.concatenate([c, np.zeros(16000 * 4, dtype=np.float32)])
        out, cut = self.eng.cut_silent_tail(np, audio)
        self.assertAlmostEqual(len(out) / 16000.0, 6 + 1.5, delta=0.05, msg="se deja 1,5 s tras la última voz (medido: menos hacía perder frases bajas)")
        self.assertAlmostEqual(cut, 4 - 1.5, delta=0.05)
        self.assertTrue(np.array_equal(out[: len(c)], c), "lo dicho no se toca")

    def test_un_dictado_que_acaba_con_voz_no_se_corta(self):
        c = self.cuerpo()
        for audio in (c, np.concatenate([c, np.zeros(8000, dtype=np.float32)]), np.concatenate([np.zeros(16000 * 3, dtype=np.float32), c])):
            out, cut = self.eng.cut_silent_tail(np, audio)
            self.assertEqual((len(out), cut), (len(audio), 0.0), "control −: sin silencio final de sobra, el audio queda entero")

    def test_en_la_duda_no_corta_ni_cuando_sobra_poco_ni_sin_voz(self):
        c = self.cuerpo(); poco = np.concatenate([c, np.zeros(int(16000 * (self.eng.TAIL_KEEP_S + 0.8)), dtype=np.float32)])
        self.assertEqual(self.eng.cut_silent_tail(np, poco)[1], 0.0, "sobra menos de TAIL_CUT_MIN_S: no merece la pena")
        sin_voz = np.zeros(16000 * 5, dtype=np.float32)
        self.assertEqual(len(self.eng.cut_silent_tail(np, sin_voz)[0]), len(sin_voz), "sin ninguna voz no corta: que decida la puerta de voz")
        self.assertEqual(len(self.eng.cut_silent_tail(np, np.zeros(100, dtype=np.float32))[0]), 100)

    def test_una_frase_final_dicha_muy_baja_queda_dentro(self):
        """El umbral es relativo al propio dictado: la frase a −28 y −34 dB bajo el cuerpo (y su cola) se conserva entera."""
        c = self.cuerpo(6)
        for baja in (-28, -30, -34):
            frase = (self.cuerpo(2)[: 16000 * 2] * 10 ** (baja / 20.0)).astype(np.float32)
            audio = np.concatenate([c, np.zeros(8000, dtype=np.float32), frase, np.zeros(16000 * 5, dtype=np.float32)])
            out, cut = self.eng.cut_silent_tail(np, audio)
            self.assertGreaterEqual(len(out), len(c) + 8000 + len(frase), f"frase a {baja} dB: entera")
            self.assertGreater(cut, 2.0)

    def test_el_ruido_de_sala_no_cuenta_como_voz_pero_tampoco_se_inventa_nada(self):
        rng = np.random.default_rng(3)
        audio = np.concatenate([self.cuerpo(), (rng.standard_normal(16000 * 5) * 10 ** (-62 / 20.0)).astype(np.float32)])
        out, cut = self.eng.cut_silent_tail(np, audio)
        self.assertGreater(cut, 3.0, "ruido a −62 dBFS bajo una voz fuerte es cola, no voz")

    def test_un_ruido_fuerte_en_la_cola_no_se_corta(self):
        """En la duda no se corta: con un fondo cerca de la voz (−30 dBFS, bajo un cuerpo a −14), todo cuenta como voz."""
        rng = np.random.default_rng(4)
        audio = np.concatenate([self.cuerpo(), (rng.standard_normal(16000 * 5) * 10 ** (-30 / 20.0)).astype(np.float32)])
        self.assertEqual(self.eng.cut_silent_tail(np, audio)[1], 0.0)


@unittest.skipUnless(os.path.isdir(MODELO), "falta el modelo de voz")
class NormalizarVozBaja(unittest.TestCase):
    """Un dictado largo grabado bajo se sube a nivel de voz normal antes de transcribir (Whisper pega «¡Gracias!» al final si va bajo).
    Solo actúa con voz clara y bajo un nivel; un dictado normal pasa intacto (el mismo objeto, byte a byte)."""

    def setUp(self):
        self.eng = cargar("skywhisper_engine")

    @staticmethod
    def voz(seg=6, p95_db=-29.0):
        """Voz de prueba con pausas (silabeo) y un p95 de tramas cercano a `p95_db`."""
        t = np.arange(16000 * seg)
        env = (np.sin(t * 0.0025) > -0.2).astype(np.float64) * (0.6 + 0.4 * np.sin(t * 0.0007))
        x = np.sin(t * 0.1) * env
        x = x / np.sqrt(np.mean(x[: len(x) // 320 * 320].reshape(-1, 320) ** 2, axis=1).max()) * 10 ** (p95_db / 20.0)
        return x.astype(np.float32)

    @staticmethod
    def p95(audio):
        k = len(audio) // 320
        return float(np.percentile(20 * np.log10(np.maximum(np.sqrt(np.mean(audio[: k * 320].astype(np.float64).reshape(k, 320) ** 2, axis=1)), 1e-9)), 95))

    def test_un_dictado_bajo_se_sube_hasta_nivel_de_voz_normal(self):
        a = self.voz(p95_db=-29.0)
        out, g = self.eng.boost_quiet(np, a)
        self.assertGreater(g, 10.0); self.assertAlmostEqual(self.p95(out), -14.0, delta=1.0)
        self.assertEqual(out.dtype, a.dtype); self.assertLessEqual(float(np.max(np.abs(out))), 0.9)

    def test_un_dictado_de_volumen_normal_pasa_byte_a_byte(self):
        for nivel in (-6.0, -14.0, -20.0, -25.0):
            a = self.voz(p95_db=nivel)
            out, g = self.eng.boost_quiet(np, a)
            self.assertIs(out, a, f"p95 {nivel} dB: no se toca"); self.assertEqual(g, 0.0)

    def test_el_ruido_de_sala_sin_voz_no_se_sube(self):
        for dbfs in (-42, -50, -62):
            ruido = (np.random.default_rng(3).standard_normal(16000 * 40) * 10 ** (dbfs / 20.0)).astype(np.float32)
            out, g = self.eng.boost_quiet(np, ruido)
            self.assertIs(out, ruido, f"ruido a {dbfs} dBFS: no es voz"); self.assertEqual(g, 0.0)

    def test_el_silencio_digital_y_lo_muy_bajo_no_se_tocan(self):
        z = np.zeros(16000 * 5, dtype=np.float32)
        self.assertEqual(self.eng.boost_quiet(np, z)[1], 0.0)
        self.assertEqual(self.eng.boost_quiet(np, self.voz(p95_db=-70.0))[1], 0.0, "por debajo de −55 dBFS no hay voz que subir")
        self.assertEqual(self.eng.boost_quiet(np, np.zeros(100, dtype=np.float32))[1], 0.0, "menos de una trama")

    def test_la_subida_tiene_tope_y_no_recorta(self):
        a = self.voz(p95_db=-43.0)                          # hace falta subir 29 dB: entra, con el tope de 25 dB
        out, g = self.eng.boost_quiet(np, a)
        self.assertAlmostEqual(g, 25.0, delta=1e-6)
        a[100] = 0.5                                        # un pico aislado: la subida sigue y el pico se limita, no la frena
        out, g = self.eng.boost_quiet(np, a)
        self.assertAlmostEqual(g, 25.0, delta=1e-6); self.assertLessEqual(float(np.max(np.abs(out))), 1.0)

    def test_si_hace_falta_mas_del_limite_no_se_sube_nada(self):
        """A −40 dB media subida (25 dB) dejaba a Whisper inventando donde el motor sin subida no lo hacía: en la duda, no se toca."""
        for nivel in (-45.5, -50.0, -53.6):                 # hace falta subir 31,5 dB o más
            a = self.voz(seg=40, p95_db=nivel); out, g = self.eng.boost_quiet(np, a)
            self.assertIs(out, a, f"p95 {nivel} dB: pasa el límite, el mismo objeto"); self.assertEqual(g, 0.0)
        a = self.voz(seg=40, p95_db=-43.5); out, g = self.eng.boost_quiet(np, a)    # 29,5 dB: justo dentro
        self.assertIsNot(out, a); self.assertAlmostEqual(g, 25.0, delta=1e-6)

    def test_pasados_60_s_no_se_sube_nada(self):
        """A 103 s y −20 dB la subida hacía inventar texto (8 de 8) donde el motor sin subida no (0 de 8); solo se sube donde se midió que ayuda."""
        justo = self.voz(seg=59, p95_db=-33.0); self.assertGreater(self.eng.boost_quiet(np, justo)[1], 15.0)
        largo = self.voz(seg=61, p95_db=-33.0); out, g = self.eng.boost_quiet(np, largo)
        self.assertIs(out, largo); self.assertEqual(g, 0.0)

    def test_un_clic_un_golpe_o_una_palabra_fuerte_no_anulan_la_subida(self):
        """El nivel lo da el p95 de las tramas, no el pico (un clic de 8 muestras dejaba la subida en 0 dB)."""
        base = self.voz(seg=40, p95_db=-43.0); _, g0 = self.eng.boost_quiet(np, base)
        casos = {"clic de 8 muestras": (320000, 8, 0.98), "teclazo de 24 muestras": (320000, 24, 0.6)}
        for nombre, (i, n, v) in casos.items():
            a = base.copy(); a[i:i + n] = v; _, g = self.eng.boost_quiet(np, a); self.assertAlmostEqual(g, g0, delta=1e-6, msg=nombre)
        a = base.copy(); a[320000:324800] *= np.float32(10 ** (30 / 20.0)); _, g = self.eng.boost_quiet(np, a)      # 0,3 s a +30 dB
        self.assertAlmostEqual(g, g0, delta=1e-6, msg="palabra fuerte")

    def test_los_picos_que_la_subida_lleva_demasiado_alto_se_limitan_con_suavidad(self):
        base = self.voz(seg=40, p95_db=-43.0); a = base.copy(); a[320000:320008] = 0.98
        out, g = self.eng.boost_quiet(np, a)
        knee = 10 ** (-1.0 / 20.0)
        self.assertLessEqual(float(np.max(np.abs(out))), 1.0, "nada pasa de 1,0")
        self.assertGreater(float(np.max(np.abs(out[320000:320008]))), knee, "el clic queda limitado, no borrado")
        quedan = np.abs(out) <= knee                                     # lo que no pasa de −1 dBFS sale exactamente multiplicado por la ganancia
        quedan[320000:320008] = False
        self.assertTrue(np.allclose(out[quedan], base[quedan] * np.float32(10 ** (g / 20.0)), rtol=1e-5, atol=1e-7))

    def test_la_voz_baja_con_ruido_de_sala_se_sube_sin_cambiar_la_relacion_voz_ruido(self):
        v = self.voz(seg=8, p95_db=-29.0); r = (np.random.default_rng(4).standard_normal(len(v)) * 10 ** (-62 / 20.0)).astype(np.float32)
        out, g = self.eng.boost_quiet(np, v + r)
        self.assertGreater(g, 10.0)
        self.assertAlmostEqual(self.p95(out) - self.p95(v + r), g, delta=0.01)


class ColaConMotor(unittest.TestCase):
    """El ayudante de verdad, por su protocolo de líneas de JSON."""

    @classmethod
    def setUpClass(cls):
        py = os.path.join(DEV, "engine", "venv", "bin", "python")
        cls.logdir = tempfile.mkdtemp(prefix="cola-log-")
        cls.p = subprocess.Popen([py, "-I", "-B", os.path.join(RAIZ, "Engine", "skywhisper_engine.py"), "--whisper-model", MODELO, "--log-dir", cls.logdir],
                                 stdin=subprocess.PIPE, stdout=subprocess.PIPE, text=True, bufsize=1, env={"PATH": "/usr/bin:/bin", "HF_HUB_OFFLINE": "1"})
        cls.n = 0
        cls.ask({"op": "warm"})

    @classmethod
    def tearDownClass(cls):
        try:
            cls.ask({"op": "shutdown"})
        except Exception:
            cls.p.kill()
        shutil.rmtree(cls.logdir, ignore_errors=True)

    @classmethod
    def ask(cls, msg):
        cls.n += 1; msg = dict(msg, id=cls.n)
        cls.p.stdin.write(json.dumps(msg) + "\n"); cls.p.stdin.flush()
        return json.loads(cls.p.stdout.readline())

    def pedir(self, audio, d):
        p = os.path.join(d, "largo.wav"); escribir_wav(p, audio)
        r = self.ask({"op": "transcribe", "wav": p})
        self.assertTrue(r["ok"], r)
        return r["text"].lower()

    @unittest.skipUnless(os.path.exists("/usr/bin/say") and os.path.exists("/usr/bin/afconvert"), "necesita `say` y `afconvert` de macOS")
    def test_el_gracias_inventado_no_aparece_y_el_dicho_se_conserva(self):
        with tempfile.TemporaryDirectory() as d:
            sin = self.pedir(voz(TEXTO, d, "sin", "Eddy"), d)       # reproducción medida: 4 «Gracias.» sobre 4 s de silencio
            self.assertGreater(len(sin), 300); self.assertNotIn("gracias", sin, "el final sin voz no debe terminar en «gracias»")
            con = self.pedir(voz(TEXTO + "Eso es todo por ahora, muchas gracias.", d, "con", "Paulina"), d)
            self.assertIn("muchas gracias", con, "control +: un «muchas gracias» dicho de verdad se conserva")

    @unittest.skipUnless(os.path.exists("/usr/bin/say") and os.path.exists("/usr/bin/afconvert"), "necesita `say` y `afconvert` de macOS")
    def test_la_frase_final_baja_se_conserva_con_el_motor_real(self):
        """El mismo cuerpo de 57 s y una última frase real a −28 y −30 dB: la conserva; también un «muchas gracias» dicho en voz baja."""
        with tempfile.TemporaryDirectory() as d:
            cuerpo = voz(TEXTO, d, "cuerpo", "Eddy").astype(np.float32)
            frases = {"lunes": ("Hablamos el lunes por la mañana.", "lunes"), "gracias": ("Muchas gracias por todo.", "por todo")}
            for clave, (texto, esperado) in frases.items():
                f = voz(texto, d, clave, "Eddy").astype(np.float32)
                for baja in (-28, -30):
                    audio = np.concatenate([cuerpo, np.zeros(8000, dtype=np.float32), f * 10 ** (baja / 20.0), np.zeros(16000 * 3, dtype=np.float32)])
                    self.assertIn(esperado, self.pedir(audio, d), f"«{texto}» a {baja} dB se conserva")

    @unittest.skipUnless(os.path.exists("/usr/bin/say") and os.path.exists("/usr/bin/afconvert"), "necesita `say` y `afconvert` de macOS")
    def test_tras_un_dictado_largo_el_silencio_final_no_produce_texto_inventado(self):
        """Cuerpo de ~37 s + 4 s de silencio: el motor corta el audio (queda anotado en su registro) y no sale nada tras la última palabra.
        Medido sin el corte: 6 a 8 de cada 12 pasadas con «Gracias por ver el video.», «¿Qué está mejor?», «¡Nos vemos!»..."""
        cuerpo_txt = TEXTO + "Y por último, confirma la fecha del lunes."
        with tempfile.TemporaryDirectory() as d:
            cuerpo = voz(cuerpo_txt, d, "cuerpo", "Eddy").astype(np.float32)
            for cola in (4, 8):
                antes = self.cortes()
                texto = self.pedir(np.concatenate([cuerpo, np.zeros(16000 * cola, dtype=np.float32)]), d).strip()
                self.assertGreater(self.cortes(), antes, f"cola de {cola} s: el motor tuvo que cortar el silencio antes de transcribir")
                self.assertTrue(texto.rstrip(".!? ").endswith("lunes"), f"cola de {cola} s: nada tras la última palabra, salió «{texto[-60:]}»")

    def dictado_largo(self, d):
        """Cuerpo de ~37 s + frase final «…para el teatro», con el p95 fijado en NIVEL_CUERPO_DBFS (la misma medida en cualquier Mac)."""
        es = "Eddy (Español (España))"          # con «Eddy» a secas, macOS puede elegir otra variante que pronuncia mal el español
        todo = np.concatenate([voz(TEXTO, d, "cuerpo", es).astype(np.float32), np.zeros(8000, dtype=np.float32),
                               voz("Después compra las entradas para el teatro.", d, "final", es).astype(np.float32)])
        return nivelado(todo)

    def dentro_del_tramo(self, audio):
        """¿Cae el nivel de este audio (con su cola) dentro del tramo en que la regla sube el volumen? Las cifras salen del propio motor."""
        e = cargar("skywhisper_engine"); p95 = p95_dbfs(audio)
        return e.QUIET_MIN_P95_DBFS <= p95 < e.QUIET_P95_DBFS and 1.0 <= e.QUIET_TARGET_DBFS - p95 <= e.QUIET_NEED_MAX_DB

    @unittest.skipUnless(os.path.exists("/usr/bin/say") and os.path.exists("/usr/bin/afconvert"), "necesita `say` y `afconvert` de macOS")
    def test_un_dictado_largo_grabado_bajo_no_acaba_en_gracias_inventado(self):
        """Cuerpo de ~37 s + frase final a −25 y −30 dB (sobre un p95 fijado, no sobre lo que dé `say` en esta Mac) y 0,3 s de cola.
        Medido sin la subida: «Gracias» inventado en 24 de 24 pasadas. Se afirma el RESULTADO (nada tras «teatro», la frase final no se pierde);
        el mecanismo (`quiet_boost` en el registro) solo si el nivel cae dentro del tramo de la regla (subida necesaria ≤ 30 dB):
        si el nivel fijado se saliera del tramo, falla la guarda del propio audio de prueba, no el motor."""
        with tempfile.TemporaryDirectory() as d:
            todo = self.dictado_largo(d)
            self.assertAlmostEqual(p95_dbfs(todo), NIVEL_CUERPO_DBFS, delta=0.05, msg="el audio de partida tiene el nivel fijado")
            for baja in (-25, -30):
                audio = np.concatenate([todo * 10 ** (baja / 20.0), np.zeros(int(16000 * 0.3), dtype=np.float32)])
                antes = self.registro("quiet_boost")
                texto = self.pedir(audio, d).strip()
                self.assertTrue(texto.rstrip(".!? ").endswith("teatro"), f"{baja} dB: nada tras «teatro» y la frase final no se pierde, salió «{texto[-60:]}»")
                self.assertNotIn("gracias", texto, f"{baja} dB: ningún «Gracias» inventado")
                self.assertTrue(self.dentro_del_tramo(audio), f"{baja} dB: el nivel fijado cae dentro del tramo de la regla (p95 {p95_dbfs(audio):.1f} dBFS)")
                self.assertGreater(self.registro("quiet_boost"), antes, f"{baja} dB: dentro del tramo, el motor tuvo que subir el volumen")

    @unittest.skipUnless(os.path.exists("/usr/bin/say") and os.path.exists("/usr/bin/afconvert"), "necesita `say` y `afconvert` de macOS")
    def test_a_menos_40_db_el_motor_no_sube_nada(self):
        """A −40 dB hace falta subir ~40 dB, más del límite: el motor no toca el audio (con media subida inventaba 4 de 4 donde sin subida 0 de 4).
        Con el nivel fijado, el p95 queda sobre −55 dBFS y la negativa es por el límite de 30 dB y no por quedar bajo el suelo."""
        with tempfile.TemporaryDirectory() as d:
            audio = np.concatenate([self.dictado_largo(d) * 10 ** (-40 / 20.0), np.zeros(int(16000 * 0.3), dtype=np.float32)])
            self.assertGreaterEqual(p95_dbfs(audio), cargar("skywhisper_engine").QUIET_MIN_P95_DBFS, "el audio no cae bajo el suelo de −55 dBFS")
            antes = self.registro("quiet_boost")
            self.pedir(audio, d)
            self.assertEqual(self.registro("quiet_boost"), antes, "a −40 dB no se sube nada")

    @classmethod
    def registro(cls, evento):
        try:
            return sum(1 for l in open(os.path.join(cls.logdir, "engine.log")) if evento in l)
        except FileNotFoundError:
            return 0

    @classmethod
    def cortes(cls):
        try:
            return sum(1 for l in open(os.path.join(cls.logdir, "engine.log")) if "silent_tail_cut" in l)
        except FileNotFoundError:
            return 0


if __name__ == "__main__":
    unittest.main()
