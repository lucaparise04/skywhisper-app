#!/usr/bin/env python3
"""Comparación de la validación (d), reforzada por la revisión del director:
  - la referencia (motor de desarrollo) tiene >= 4 palabras y CONTIENE la frase con que se generó el audio (`say`);
  - el texto del motor embebido coincide con la referencia en >= 98 % de las palabras.
Dos textos vacíos coinciden al 100 %, por eso la referencia vacía o distinta de la frase hace fallar (no es un 100 % válido).
Uso: comparar_texto.py --frase F --referencia R --obtenido O   |   comparar_texto.py --autoprueba      Sale 0 si pasa."""
import argparse, difflib, re, sys, unicodedata

NUM = {str(i): w for i, w in enumerate("cero uno dos tres cuatro cinco seis siete ocho nueve diez once doce trece catorce quince dieciseis diecisiete dieciocho diecinueve veinte".split())}
NUM.update({"21": "veintiuno", "22": "veintidos", "30": "treinta"})

def palabras(t):
    t = unicodedata.normalize("NFD", (t or "").lower())
    t = "".join(c for c in t if unicodedata.category(c) != "Mn")
    return [NUM.get(w, w) for w in re.findall(r"[a-z0-9]+", t)]

def contiene(texto, frase):
    t, f = palabras(texto), palabras(frase)
    return bool(f) and any(t[i:i + len(f)] == f for i in range(len(t) - len(f) + 1))

def evaluar(frase, ref, obt):
    r, o = palabras(ref), palabras(obt)
    if len(r) < 4: return False, "la referencia tiene %d palabras (< 4)" % len(r)
    if not contiene(ref, frase): return False, "la referencia no contiene la frase dicha"
    s = difflib.SequenceMatcher(None, r, o).ratio()
    return s >= 0.98, "coincidencia %.1f %% de las palabras (mínimo 98 %%)" % (100 * s)

def autoprueba():
    f = "Nos vemos mañana a las diez."; ok = True
    casos = [("igual con cifra por palabra", f, "Nos vemos mañana a las 10.", "Nos vemos mañana a las diez.", True),
             ("referencia vacía y obtenido vacío", f, "", "", False),
             ("referencia distinta de la frase", f, "Hello this is a different text", "Hello this is a different text", False),
             ("obtenido distinto", f, f, "Nos vemos pasado mañana a las doce.", False),
             ("obtenido vacío", f, f, "", False)]
    for nombre, fr, r, o, esperado in casos:
        got, why = evaluar(fr, r, o); bien = got == esperado; ok &= bien
        print(("OK   " if bien else "FALLA"), "autoprueba:", nombre, "→", "pasa" if got else "falla", "(%s)" % why)
    return ok

if __name__ == "__main__":
    ap = argparse.ArgumentParser(); ap.add_argument("--frase"); ap.add_argument("--referencia"); ap.add_argument("--obtenido"); ap.add_argument("--autoprueba", action="store_true")
    a = ap.parse_args()
    if a.autoprueba: sys.exit(0 if autoprueba() else 1)
    ok, why = evaluar(a.frase, a.referencia, a.obtenido); print(why); sys.exit(0 if ok else 1)
