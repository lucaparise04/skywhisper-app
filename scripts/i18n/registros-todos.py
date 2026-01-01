#!/usr/bin/env python3
"""Escribe un `skywhisper.log` de PRUEBA con una línea por CADA código del catálogo de Registros (`logs.msg.*` y las tres razones de `capture_discarded`
más la desconocida), para que la pantalla «registros-todos» de la matriz pinte todas las frases (la matriz vieja pintaba solo unas pocas líneas).
Uso: registros-todos.py <carpeta-de-datos> [<parte> <de-cuántas>]   (la parte 1 de 3 lleva el primer tercio de los códigos…) → escribe <carpeta>/logs/skywhisper.log. Son códigos y cifras inventadas: ningún dato de nadie."""
import os, re, sys

RAIZ = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
ES = os.path.join(RAIZ, "Sources/SkyWhisperCore/Resources/es.lproj/Logs.strings")
PARTES = ["app", "pipeline", "asr", "audio", "insertion", "cleanup", "hotkey", "permissions", "pill", "storage"]
ERRORES = re.compile(r"failed|killed|full|error")      # los códigos que fallan salen como «error»: así se ve también la fila semibold con su icono


def codigos():
    src = open(ES, encoding="utf8").read()
    ev = re.findall(r'^"logs\.msg\.([a-z0-9_]+)"', src, re.M)
    why = re.findall(r'^"logs\.discard\.([a-z0-9_]+)"', src, re.M)
    return ev, why


def main(datos, parte=1, de=1):
    ev, why = codigos()
    if len(ev) < 50 or len(why) < 3: sys.exit("registros-todos: el catálogo parece incompleto (%d códigos, %d razones)" % (len(ev), len(why)))
    filas = [(e, "") for e in ev] + [("capture_discarded", "why=" + w) for w in why if w != "unknown"] + [("capture_discarded", "why=razon_nueva")]
    n = len(filas); filas = filas[(parte - 1) * n // de: parte * n // de]
    d = os.path.join(datos, "logs"); os.makedirs(d, exist_ok=True)
    with open(os.path.join(d, "skywhisper.log"), "w", encoding="utf8") as f:
        for i, (e, campos) in enumerate(filas):
            s = i % 60; ms = (i * 137) % 1000
            nivel = "error" if ERRORES.search(e) else "info"
            extra = (campos + " " if campos else "") + "ms=%d" % (i * 7)
            f.write("2026-12-15T12:%02d:%02d.%03dZ %s %s %s %s\n" % (i // 60, s, ms, nivel, PARTES[i % len(PARTES)], e, extra.strip()))
    print("registros-todos: parte %d de %d, %d líneas (el catálogo tiene %d códigos + %d razones de descarte)" % (parte, de, len(filas), len(ev), len(why)))


if __name__ == "__main__":
    main(sys.argv[1], *(int(x) for x in sys.argv[2:4]))
