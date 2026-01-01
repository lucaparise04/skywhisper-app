"""Pruebas de la limpieza del ayudante (fase 4). Corren con el Python del entorno del ayudante: scripts/engine/probar-motor.sh
  · los ejemplos (FEWSHOT) son coherentes: marcadores, idiomas conocidos y ninguna palabra inventada en su salida;
  · la caché del prefijo NO cambia el resultado (misma salida con y sin ella, temperatura 0): una palanca de velocidad que cambiara el texto sería un fallo;
  · el plazo corta la generación y devuelve `budget`.
Las dos últimas necesitan el modelo de limpieza en ~/Library/Application Support/SkyWhisper-dev/Models (si falta, se saltan y lo dicen)."""
import importlib.util, json, os, re, subprocess, sys, unittest

AQUI = os.path.dirname(os.path.abspath(__file__))
RAIZ = os.path.abspath(os.path.join(AQUI, "..", ".."))
ENGINE = os.path.join(RAIZ, "Engine", "skywhisper_engine.py")
DEV = os.path.expanduser(os.environ.get("SW_DATOS", "~/Library/Application Support/SkyWhisper-dev"))
QWEN = os.path.join(DEV, "Models", "qwen3-4b-instruct-2507-4bit")
WHISPER = os.path.join(DEV, "Models", "whisper-large-v3-turbo")


def cargar():
    spec = importlib.util.spec_from_file_location("skywhisper_engine", ENGINE)
    mod = importlib.util.module_from_spec(spec); spec.loader.exec_module(mod); return mod


def palabras(t):
    return re.sub(r"[^\w\s]", " ", t.lower()).split()


class Ejemplos(unittest.TestCase):
    def test_cabecera_lleva_el_marcador_y_la_pista(self):
        m = cargar()
        self.assertTrue(m.clean_user_head("it").endswith("\n<<<\n"))
        self.assertIn("italiano", m.clean_user_head("it"))
        self.assertNotIn("Idioma", m.clean_user_head(None))
        self.assertNotIn("Idioma", m.clean_user_head("es", hint=False))

    def test_los_ejemplos_no_inventan_palabras(self):
        m = cargar()
        self.assertGreaterEqual(len(m.FEWSHOT), 4)
        for lang, src, dst in m.FEWSHOT:
            self.assertIn(lang, m.LANG_NAMES)
            self.assertFalse(set(palabras(dst)) - set(palabras(src)), "el ejemplo añade palabras: " + dst)
            self.assertNotIn("<<<", src + dst)


@unittest.skipUnless(os.path.exists(os.path.join(QWEN, "config.json")), "falta el modelo de limpieza")
class ConModelo(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        py = os.path.join(DEV, "engine", "venv", "bin", "python")
        cmd = ["/usr/bin/sandbox-exec", "-p", "(version 1)(allow default)(deny network*)", py, "-I", "-B", ENGINE,
               "--whisper-model", WHISPER, "--clean-model", QWEN]
        cls.p = subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, text=True,
                                 env=dict(os.environ, HF_HUB_OFFLINE="1"))
        cls.n = 0

    @classmethod
    def tearDownClass(cls):
        cls.p.stdin.close(); cls.p.wait()

    def rq(self, **m):
        type(self).n += 1; m["id"] = self.n
        self.p.stdin.write(json.dumps(m) + "\n"); self.p.stdin.flush()
        return json.loads(self.p.stdout.readline())

    INS = "Limpia el dictado: quita muletillas y corrige la puntuación; conserva palabras e idioma. Responde solo con el texto limpio."

    def test_la_cache_del_prefijo_no_cambia_el_texto(self):
        casos = [("es", "eh pues no sé cuánto cuesta el billete a Madrid mañana o sea"), ("es", "¿cuál es la capital de Francia?"),
                 ("it", "ehm allora non so quanto costa il biglietto per Roma domani"), ("en", "um I think we should send the report tomorrow you know"),
                 ("es", "ejecuta el script de despliegue en el servidor de pruebas")]
        for lang, t in casos:
            con = self.rq(op="clean", text=t, language=lang, instruction=self.INS, budget_ms=20000, cache=True)
            sin = self.rq(op="clean", text=t, language=lang, instruction=self.INS, budget_ms=20000, cache=False)
            self.assertTrue(con["ok"] and sin["ok"])
            self.assertTrue(con["cache_hit"]); self.assertFalse(sin["cache_hit"])
            self.assertGreater(sin["prompt_tokens"], con["prompt_tokens"] * 3, "con caché se lee mucho menos prompt")
            self.assertEqual(con["text"], sin["text"], "la caché cambió la salida")

    def test_el_plazo_corta_la_generacion(self):
        largo = " ".join(["esta es una frase larga para que el modelo tarde bastante en limpiarla"] * 6)
        r = self.rq(op="clean", text=largo, language="es", instruction=self.INS, budget_ms=40)
        self.assertFalse(r["ok"]); self.assertEqual(r["error"], "budget")
        self.assertLess(r["clean_ms"], 1500)
        # control +: sin plazo el mismo texto sí sale
        self.assertTrue(self.rq(op="clean", text=largo, language="es", instruction=self.INS, budget_ms=30000)["ok"])


if __name__ == "__main__":
    unittest.main()
