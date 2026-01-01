"""Prueba: el sustituto de `mlx_whisper.timing` permite importar mlx_whisper SIN numba, scipy ni torch,
y falla con un error claro si alguien pide marcas de tiempo por palabra. Corre con el Python del entorno del ayudante:
    scripts/engine/probar-motor.sh
Control negativo: sin el sustituto, `import mlx_whisper` falla en este entorno (por eso el sustituto hace falta)."""
import importlib.util
import os
import subprocess
import sys
import unittest

AQUI = os.path.dirname(os.path.abspath(__file__))
ENGINE = os.path.join(AQUI, "..", "..", "Engine", "skywhisper_engine.py")


def cargar_motor():
    spec = importlib.util.spec_from_file_location("skywhisper_engine", ENGINE)
    mod = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(mod)   # solo definiciones; main() no corre
    return mod


class TimingStub(unittest.TestCase):
    def test_paquetes_pesados_no_estan_instalados(self):
        for nombre in ("torch", "numba", "llvmlite", "scipy"):
            self.assertIsNone(importlib.util.find_spec(nombre), nombre + " no debería estar en el entorno recortado")

    def test_sin_el_sustituto_mlx_whisper_no_importa(self):   # control negativo, en un proceso limpio
        r = subprocess.run([sys.executable, "-I", "-c", "import mlx_whisper"], capture_output=True, text=True)
        self.assertNotEqual(r.returncode, 0)
        self.assertTrue("numba" in r.stderr or "scipy" in r.stderr, r.stderr[-300:])

    def test_con_el_sustituto_importa_y_las_marcas_por_palabra_fallan_claro(self):
        codigo = (
            "import importlib.util, sys\n"
            "spec = importlib.util.spec_from_file_location('e', %r); m = importlib.util.module_from_spec(spec); spec.loader.exec_module(m)\n"
            "m.install_timing_stub()\n"
            "import mlx_whisper\n"
            "from mlx_whisper import timing\n"
            "assert getattr(timing, '__skywhisper_stub__', False), 'no es el sustituto'\n"
            "try:\n"
            "    timing.add_word_timestamps()\n"
            "except RuntimeError as e:\n"
            "    print('OK', str(e)[:40])\n"
            "else:\n"
            "    raise SystemExit('el sustituto no falló')\n" % os.path.abspath(ENGINE)
        )
        r = subprocess.run([sys.executable, "-I", "-c", codigo], capture_output=True, text=True)
        self.assertEqual(r.returncode, 0, r.stderr[-400:])
        self.assertIn("OK word_timestamps", r.stdout)


if __name__ == "__main__":
    unittest.main(verbosity=2)
