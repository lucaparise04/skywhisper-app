#!/usr/bin/env python3
"""Genera docs/i18n/REVISION-ITALIANO.md: la hoja que revisa el usuario. Una fila por clave del catálogo: clave · español · italiano · pantalla · estado.
No lleva datos del usuario (solo textos de la interfaz). Comprueba antes de escribir: tantas filas como claves, 0 italianos vacíos y 0 variantes prohibidas del glosario.
Exit 0 si escribe la hoja; 1 si algo no cuadra. Se ejecuta con `python3 -I` (lo llama scripts/i18n/revision.sh)."""
import os, plistlib, re, sys

RAIZ = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
RES = os.path.join(RAIZ, "Sources/SkyWhisperCore/Resources")
SALIDA = os.path.join(RAIZ, "docs/i18n/REVISION-ITALIANO.md")
PANTALLA = {  # tabla → dónde sale
    "Section": "Barra lateral: los seis apartados", "Home": "Inicio", "Engine": "Estado del motor: barra lateral, Inicio, menú y píldora",
    "Hotkey": "Ajustes › Tecla para dictar", "Common": "Botones y avisos que se repiten", "Dictionary": "Diccionario", "Voice": "Diccionario › Atajos de voz",
    "Settings": "Ajustes", "Paste": "Ajustes › Pegar el último dictado", "Privacy": "Ajustes › Privacidad", "Catstyle": "Estilo › Estilo por tipo de app",
    "Logs": "Registros", "Pill": "La píldora", "App": "Ventana principal: barra lateral y avisos", "Platform": "Permisos de macOS, micrófono y rótulo del icono de la barra",
    "Daterange": "Biblioteca › filtro de fecha", "Welcome": "Bienvenida (6 pasos)", "Menu": "Menú de la barra y diálogo de salir",
}
EXTRA = [  # (prefijo de clave, pantalla) más fino que la tabla
    ("settings.history.", "Aviso de datos: el historial"), ("settings.recovered.", "Aviso de datos: los ajustes"), ("settings.unreadable.", "Aviso de datos: los ajustes"),
    ("settings.saveFailed.notice", "Aviso de datos: los ajustes"), ("settings.limit.", "Píldora y avisos al dictar: tope de duración"),
    ("settings.retention.", "Ajustes › Audio guardado"), ("settings.audio.", "Ajustes › Audio guardado"), ("settings.mic.", "Ajustes › Micrófono"),
    ("settings.login.", "Ajustes › Abrir al encender la Mac"), ("settings.sounds.", "Ajustes › Sonidos"), ("settings.hotkey.", "Ajustes › Tecla para dictar"),
    ("welcome.step", "Bienvenida: contador de pasos"), ("welcome.ribbon", "Inicio: cinta «Descargando la limpieza»"), ("welcome.translocated", "Aviso de mover la app a Aplicaciones"),
    ("welcome.problem.", "Bienvenida › paso 1: comprobaciones"), ("welcome.check", "Bienvenida › paso 1: comprobaciones"), ("welcome.memory", "Bienvenida › paso 1: comprobaciones"),
    ("welcome.welcome", "Bienvenida › paso 1"), ("welcome.download", "Bienvenida › paso 2: descarga"), ("welcome.consent", "Bienvenida › paso 2: descarga"),
    ("welcome.optionalCleanup", "Bienvenida › paso 2: descarga"), ("welcome.failure.", "Bienvenida › paso 2: descarga"), ("welcome.progress", "Bienvenida › paso 2: descarga"),
    ("welcome.eta", "Bienvenida › paso 2: descarga"), ("welcome.permissions", "Bienvenida › paso 3: permisos"), ("welcome.why.", "Bienvenida › paso 3: permisos"),
    ("welcome.state.", "Bienvenida › paso 3: permisos"), ("welcome.allow", "Bienvenida › paso 3: permisos"), ("welcome.openPanel", "Bienvenida › paso 3: permisos"),
    ("welcome.reopen", "Bienvenida › paso 3: permisos"), ("welcome.key", "Bienvenida › paso 4: tu tecla"), ("welcome.try", "Bienvenida › paso 5: prueba"),
    ("welcome.ready", "Bienvenida › paso 6: listo"), ("welcome.notReady", "Bienvenida › paso 6: listo"), ("welcome.missingVoice", "Bienvenida › paso 6: listo"),
    ("welcome.launchAtLogin", "Bienvenida › paso 6: listo"), ("welcome.finish", "Bienvenida › paso 6: listo"),
    ("home.today", "Inicio: hoy"), ("home.heading.", "Inicio: título"), ("home.tagline.", "Inicio: frase bajo el título"), ("home.gesture.", "Inicio: gestos"),
    ("home.last.", "Inicio: último dictado"), ("home.repaste.", "Inicio: último dictado (aviso al volver a pegar)"), ("home.perm.", "Inicio: permisos"),
    ("home.chart.", "Inicio: gráfico de la semana"), ("home.nb.", "Inicio: recuentos"), ("home.weekFootnote", "Inicio: pie del gráfico"), ("home.lastMeta", "Inicio: último dictado"),
    ("menu.quitDialog.", "Diálogo de salir"), ("menu.main.", "Menú de la app (Edición, Ventana)"), ("menu.state.", "Menú de la barra: primera línea"),
    ("logs.part.", "Registros: nombre de la parte"), ("logs.msg.", "Registros: frase de cada código"), ("logs.discard.", "Registros: frase de cada código"),
    ("settings.learn.", "Ajustes › Aprender de mis correcciones"), ("settings.data.", "Ajustes › Tus datos"), ("settings.footer", "Ajustes (pie)"),
]


def leer(lang):
    out, d = {}, os.path.join(RES, f"{lang}.lproj")
    for f in sorted(os.listdir(d)):
        tabla, ext = os.path.splitext(f); ruta = os.path.join(d, f)
        if ext == ".strings":
            src = re.sub(r"/\*.*?\*/", "", open(ruta, encoding="utf8").read(), flags=re.S)
            for m in re.finditer(r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', src):
                out[m.group(1)] = (tabla, m.group(2).replace('\\"', '"').replace("\\n", " ").replace("\\\\", "\\"))
        elif ext == ".stringsdict":
            for k, v in plistlib.load(open(ruta, "rb")).items():
                c = next((x for x in v.values() if isinstance(x, dict)), {})
                out[k] = (tabla, " / ".join(c[f] for f in ("one", "other") if f in c))
    return out


def glosario_prohibidas():
    out = []
    for ln in open(os.path.join(RAIZ, "docs/i18n/GLOSARIO.md"), encoding="utf8"):
        c = [x.strip() for x in ln.strip().strip("|").split("|")]
        if len(c) >= 5 and not set(ln.strip()) <= set("|-: ") and c[0].lower() != "español" and c[4] not in ("", "—", "-"):
            out += [v.strip().strip("`").lower() for v in c[4].split(",") if v.strip()]
    return out


def pantalla(tabla, clave):
    for pre, p in EXTRA:
        if clave.startswith(pre): return p
    return PANTALLA.get(tabla, tabla)


def celda(s): return s.replace("|", "\\|")


def main():
    es, it = leer("es"), leer("it")
    if set(es) != set(it): print("revisión: las claves de es e it no coinciden"); return 1
    vacias = [k for k, (_, t) in it.items() if not t.strip()]
    if vacias: print("revisión: italiano vacío en", vacias[:5]); return 1
    filas = sorted(es, key=lambda k: (es[k][0] != "Section", es[k][0], k))
    malas = [(k, v) for k in filas for v in glosario_prohibidas() if re.search(r"\b" + re.escape(v) + r"\b", it[k][1].lower())]
    if malas: print("revisión: variantes prohibidas del glosario en el italiano:", malas[:5]); return 1
    L = ["# Revisión del italiano de SkyWhisper", "",
         "> Generada por `scripts/i18n/revision.sh` desde `Sources/SkyWhisperCore/Resources/{es,it}.lproj`. **No se edita a mano**: si corriges un texto, el cambio va al `.strings`",
         "> de esa clave y esta hoja se vuelve a generar. Solo lleva textos de la interfaz (ningún dato del usuario). `%@`, `%lld` y `%1$@` son huecos que la app rellena.",
         "> Los términos fijos están en `docs/i18n/GLOSARIO.md` (Impostazioni, Dettatura, Libreria…): si cambias uno, cámbialo en todas las filas.", "",
         f"**{len(filas)} claves · 0 revisadas por el usuario.** Estado de cada fila: `sin revisar` hasta que el usuario la lea; escribe `✓` si está bien o la corrección en esa celda.", "",
         "| # | Clave | Español | Italiano | Pantalla | Estado |", "|---|---|---|---|---|---|"]
    for n, k in enumerate(filas, 1):
        L.append(f"| {n} | `{k}` | {celda(es[k][1])} | {celda(it[k][1])} | {pantalla(es[k][0], k)} | sin revisar |")
    open(SALIDA, "w", encoding="utf8").write("\n".join(L) + "\n")
    print(f"revisión: {len(filas)} filas (una por clave), 0 italianos vacíos, 0 variantes prohibidas → docs/i18n/REVISION-ITALIANO.md")
    return 0


sys.exit(main())
