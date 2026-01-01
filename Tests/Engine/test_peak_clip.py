"""Un solo pico anula la subida. `boost_quiet` limita la ganancia para que el PICO no pase de −1 dBFS; un clic de teclado, un golpe
al micro o una palabra dicha más fuerte bastan para dejar la subida en menos de 1 dB, y entonces el dictado largo en voz baja vuelve a acabar con texto
inventado (motor real: «Gracias» 2 de 2 con un clic de 8 muestras en español, −30 dB). Las rojas lo son a propósito. Se lanza como script desde la raíz."""
import os, sys, unittest
import numpy as np
sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_cola import NormalizarVozBaja, cargar


class SubidaConPicos(unittest.TestCase):
    def setUp(self):
        self.eng = cargar("skywhisper_engine"); self.base = NormalizarVozBaja.voz(seg=40, p95_db=-43.0)

    def test_control_positivo_sin_pico_la_voz_baja_se_sube(self):
        _, g = self.eng.boost_quiet(np, self.base); self.assertGreater(g, 20.0)

    def test_control_negativo_volumen_normal_pasa_el_mismo_objeto(self):
        a = NormalizarVozBaja.voz(seg=40, p95_db=-14.0); out, g = self.eng.boost_quiet(np, a); self.assertIs(out, a); self.assertEqual(g, 0.0)

    def test_un_clic_no_deberia_anular_la_subida(self):
        a = self.base.copy(); a[320000:320008] = 0.98            # 8 muestras a −0,2 dBFS: un clic
        _, g = self.eng.boost_quiet(np, a); self.assertGreater(g, 20.0, f"con un clic la subida quedó en {g:.1f} dB")

    def test_una_palabra_mas_fuerte_no_deberia_dejar_la_subida_a_medias(self):
        a = self.base.copy(); a[320000:324800] = a[320000:324800] * 10 ** (30 / 20.0)    # 0,3 s a +30 dB (una voz que sube de golpe)
        _, g = self.eng.boost_quiet(np, a); self.assertGreater(g, 20.0, f"con una palabra fuerte la subida quedó en {g:.1f} dB")


if __name__ == "__main__":
    unittest.main()
