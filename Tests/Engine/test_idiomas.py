"""F2 · idiomas por tramos: las piezas puras del motor (partir por pausas, unir tramos, agrupar por idioma, la pista de la limpieza).
Corre con el Python del entorno del ayudante: scripts/engine/probar-motor.sh. La lectura real del idioma (con el modelo) la miden
scripts/f2/evaluar.py (mezcla y frases cortas) y scripts/f2/motor.py (voz real)."""
import os
import sys
import unittest

import numpy as np

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
from test_timing_stub import cargar_motor  # noqa: E402

M = cargar_motor()
SR = 16000


def voz(segundos):
    t = np.arange(int(segundos * SR)) / SR
    return (0.3 * np.sin(2 * np.pi * 220 * t)).astype(np.float32)


def silencio(segundos):
    return np.zeros(int(segundos * SR), dtype=np.float32)


class TramosPorPausas(unittest.TestCase):
    def test_una_pausa_de_0_3_s_parte_el_dictado_por_su_mitad(self):
        audio = np.concatenate([voz(1.5), silencio(0.3), voz(1.5)])
        ch = M.voiced_chunks(np, audio)
        self.assertEqual(len(ch), 2)
        corte = ch[0]["b"] / SR
        self.assertAlmostEqual(corte, 1.5 + 0.15, delta=0.05)
        self.assertEqual(ch[0]["b"], ch[1]["a"])
        self.assertEqual((ch[0]["a"], ch[1]["b"]), (0, len(audio)))

    def test_control_negativo_una_pausa_corta_no_parte(self):
        audio = np.concatenate([voz(1.5), silencio(0.15), voz(1.5)])
        self.assertEqual(len(M.voiced_chunks(np, audio)), 1)

    def test_el_silencio_de_los_bordes_no_cuenta_como_pausa(self):
        audio = np.concatenate([silencio(0.8), voz(2.0), silencio(0.8)])
        self.assertEqual(len(M.voiced_chunks(np, audio)), 1)

    def test_sin_voz_no_hay_tramos(self):
        self.assertEqual(M.voiced_chunks(np, silencio(2.0)), [])


class UnirYAgrupar(unittest.TestCase):
    def chunks(self, voiced):
        out, a = [], 0
        for v in voiced:
            out.append({"a": a, "b": a + 1000, "voiced_s": v}); a += 1000
        return out

    def test_los_tramos_cortos_se_unen_hasta_tener_voz_suficiente(self):
        u = M.merge_units(self.chunks([0.6, 0.6, 0.6, 2.0]))
        self.assertEqual([x["voiced_s"] >= M.UNIT_MIN_S for x in u], [True] * len(u))
        self.assertEqual((u[0]["a"], u[-1]["b"]), (0, 4000))

    def test_una_unidad_larga_no_se_une(self):
        self.assertEqual(len(M.merge_units(self.chunks([3.0, 3.0]))), 2)

    def test_la_ultima_unidad_corta_se_pega_a_la_anterior(self):
        u = M.merge_units(self.chunks([3.0, 0.5]))
        self.assertEqual(len(u), 1)

    def test_agrupa_por_idioma_y_los_tramos_sin_idioma_heredan(self):
        ch = self.chunks([3, 3, 3, 3])
        self.assertEqual(M.plan_groups(ch, ["es", None, "it", "it"]), [("es", 0, 2000), ("it", 2000, 4000)])
        self.assertEqual(M.plan_groups(ch, [None, "it", None, "es"]), [("it", 0, 3000), ("es", 3000, 4000)])

    def test_un_tramo_sin_idioma_hereda_el_de_antes_no_el_primero_del_dictado(self):
        self.assertEqual(M.plan_groups(self.chunks([3, 3, 3]), ["it", "es", None]), [("it", 0, 1000), ("es", 1000, 3000)])

    def test_un_solo_idioma_es_un_solo_grupo(self):
        self.assertEqual(len(M.plan_groups(self.chunks([3, 3]), ["es", "es"])), 1)
        self.assertEqual(M.plan_groups(self.chunks([3, 3]), [None, None]), [])


class Umbral(unittest.TestCase):
    def test_solo_cuenta_un_idioma_muy_seguro(self):
        self.assertIsNone(M.switch_language("en", 0.96))      # «iPhone, MacBook» da 0,96 en un dictado en español (medido)
        self.assertEqual(M.switch_language("it", 0.995), "it")


class ConfirmarCambios(unittest.TestCase):
    def test_un_trozo_que_la_lectura_rapida_da_en_otro_idioma_se_confirma_con_la_deteccion_entera(self):
        # «mi iPhone, mi MacBook»: la lectura rápida dice «en»; la detección entera sobre ese trozo dice «es» → no es un cambio de idioma.
        self.assertEqual(M.confirm_switches(["es", "en", "es"], "es", lambda i: ("es", 0.99)), ["es", None, "es"])
        # Un trozo realmente en italiano: la detección entera lo confirma con seguridad → se queda.
        self.assertEqual(M.confirm_switches(["es", "it"], "es", lambda i: ("it", 0.995)), ["es", "it"])
        # Control −: el otro idioma pero sin seguridad (0,9) tampoco cuenta.
        self.assertEqual(M.confirm_switches(["es", "it"], "es", lambda i: ("it", 0.9)), ["es", None])

    def test_solo_se_confirman_los_trozos_que_difieren(self):
        pedidos = []
        M.confirm_switches(["es", "es", "it"], "es", lambda i: (pedidos.append(i) or ("it", 0.99)))
        self.assertEqual(pedidos, [2])


class PistaDeLimpieza(unittest.TestCase):
    def test_un_idioma_como_siempre(self):
        h = M.clean_user_head("es")
        self.assertIn("Idioma del texto: español; conserva ese idioma, no lo traduzcas.", h)

    def test_una_mezcla_conserva_cada_parte(self):
        h = M.clean_user_head("es+it")
        self.assertIn("español y italiano", h)
        self.assertIn("conserva cada parte en su idioma", h)
        self.assertNotIn("Idioma del texto", h)


if __name__ == "__main__":
    unittest.main()
