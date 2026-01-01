#!/usr/bin/env python3
"""Capa «pantallas» del instrumento i18n: lee con OCR (Vision, local, sin red) una captura de la app y comprueba
  · corte   — cada frase de 2 o más palabras que la pantalla pintó aparece COMPLETA: si se ven sus dos primeras palabras y faltan las dos últimas, está cortada;
  · pseudo  — con el idioma «pseudo» (todo texto que pasa por L va entre corchetes), no queda en pantalla ninguna palabra que no salga de una frase registrada
              ni del permitido de datos (scripts/i18n/pantallas-datos.txt): lo que se lee sin corchetes no pasó por L (un literal suelto).
Uso (lo llama scripts/i18n/pantallas.sh; se ejecuta con `python3 -I`):
  pantallas.py corte  --ocr SALIDA_OCR --idioma es|en|it (--claves FILE | --frases FILE)
  pantallas.py pseudo --ocr SALIDA_OCR (--claves FILE | --frases FILE) [--datos FILE[,FILE]]
  --claves FILE  claves que `capturar --claves` registró al pintar (una por línea); las frases salen del catálogo del idioma
  --frases FILE  frases en claro, una por línea (para las pruebas con una vista de prueba); `%@`, `%lld`… valen como hueco
Exit 0 sin hallazgos, 1 con hallazgos, 2 si falla algo del propio instrumento."""
import difflib, os, plistlib, re, sys, unicodedata

RAIZ = os.path.abspath(os.path.join(os.path.dirname(__file__), "..", ".."))
RES = os.path.join(RAIZ, "Sources/SkyWhisperCore/Resources")
HUECO = re.compile(r"%(?:\d+\$)?[-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h)?[@dDuUxXfeEgGcCsSp]")


def norm(s):
    s = unicodedata.normalize("NFD", s)
    s = "".join(c for c in s if not unicodedata.combining(c)).lower()
    return re.sub(r"[^a-z0-9]+", " ", s).split()      # el apóstrofo separa («un'autorizzazione» = «un autorizzazione»): el OCR lo lee a veces con un espacio delante («un 'autorizzazione»).


LI = str.maketrans("l1", "ii")      # el OCR confunde «l», «i» y «1» sobre fondo oscuro («tecia» por «tecla»): se comparan como la misma letra


def parecidas(a, b):
    """Dos palabras leídas por OCR: iguales, o casi (una letra distinta en palabras de 5 o más; «l» e «i» cuentan como la misma)."""
    if a == b: return True
    if len(a) < 5 or len(b) < 5: return False
    a, b = a.translate(LI), b.translate(LI)
    return a == b or difflib.SequenceMatcher(None, a, b).ratio() >= 0.84


def contiene(palabras, seq, difuso=True):
    """¿Está `seq` seguida dentro de `palabras`? Con `difuso`, una letra mal leída por el OCR no impide la coincidencia; sin él, las palabras han de ser iguales
    (para decidir si una frase está pintada: así una frase que solo se parece no se toma por la pintada)."""
    n = len(seq)
    if n == 0: return True
    igual = parecidas if difuso else (lambda a, b: a == b)
    for i in range(len(palabras) - n + 1):
        if all(igual(palabras[i + j], seq[j]) for j in range(n)): return True
    return False


# ---------------------------------------------------------------- catálogo
def leer_catalogo(lang):
    """{clave: [textos]} del idioma (un .strings por tabla; un .stringsdict da sus variantes)."""
    out = {}
    d = os.path.join(RES, f"{lang}.lproj")
    for f in sorted(os.listdir(d)):
        ruta = os.path.join(d, f)
        if f.endswith(".strings"):
            src = re.sub(r"/\*.*?\*/", "", open(ruta, encoding="utf8").read(), flags=re.S)
            for m in re.finditer(r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', src):
                out[m.group(1)] = [m.group(2).replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")]
        elif f.endswith(".stringsdict"):
            for k, v in plistlib.load(open(ruta, "rb")).items():
                vs = []
                for sub in v.values():
                    if isinstance(sub, dict): vs += [x for kk, x in sub.items() if kk in ("zero", "one", "two", "few", "many", "other")]
                out[k] = vs
    return out


def pseudo(s):
    import math
    return "[" + s + "·" * max(1, math.ceil(len(s) * 0.3)) + "]"


def frases_de_claves(claves, lang):
    cat = leer_catalogo("en" if lang == "pseudo" else lang)
    fr = []
    for k in dict.fromkeys(claves):
        for t in cat.get(k, []): fr.append(t)
    return fr


def leer_lineas(ruta):
    return [l.rstrip("\n") for l in open(ruta, encoding="utf8") if l.strip() and not l.startswith("#")]


# ---------------------------------------------------------------- OCR
def leer_ocr(ruta):
    """[(x0, y0, x1, y1, texto)] de la salida de scripts/i18n/ocr.swift (una sola imagen)."""
    out = []
    for ln in open(ruta, encoding="utf8"):
        ln = ln.rstrip("\n")
        if ln.startswith("#") or "\t" not in ln: continue
        caja, texto = ln.split("\t", 1)
        try: x0, y0, x1, y1 = (float(v) for v in caja.split())
        except ValueError: continue
        out.append((x0, y0, x1, y1, texto))
    return out


def cadenas(lineas):
    """Lista de listas de palabras: cada línea sola y cada línea seguida de las que tiene debajo (una frase partida en varias líneas)."""
    res = []
    for a in lineas:
        cur, texto = a, norm(a[4]); res.append(list(texto))
        for _ in range(4):
            sig = [b for b in lineas if b is not cur and b[3] <= cur[1] + 0.012 and cur[1] - b[3] < 0.06
                   and min(cur[2], b[2]) - max(cur[0], b[0]) > 0.3 * min(cur[2] - cur[0], b[2] - b[0])]
            if not sig: break
            cur = max(sig, key=lambda b: b[3]); texto = texto + norm(cur[4]); res.append(list(texto))
    return res


# ---------------------------------------------------------------- comprobaciones
def tramos(frase):
    """Los tramos de texto fijo de una frase con huecos: «Cuando dices %@ hoy» → ['Cuando dices', 'hoy']."""
    return [t for t in (x.strip() for x in HUECO.split(frase)) if norm(t)]


def comprobar_corte(lineas, frases):
    """Hallazgos: frases que se ven por el principio y no por el final."""
    cs = cadenas(lineas); problemas = []; vistas = 0
    # Variantes de un plural («removed %lld word.» / «removed %lld words.»): se pinta una sola; solo es un hallazgo si ninguna de la familia (mismo principio y mismo hueco, solo cambia el final) se ve completa.
    familias = {}
    for fr in dict.fromkeys(frases):
        t = tramos(re.sub(r"\S*[⌘⌥⌃⇧]\S*", " ", fr))
        if len(t) >= 2 and HUECO.search(fr): familias.setdefault((tuple(tuple(norm(x)) for x in t[:-1])), []).append(fr)
    def hermana_completa(fr):
        t = tramos(re.sub(r"\S*[⌘⌥⌃⇧]\S*", " ", fr))
        if len(t) < 2: return False
        for otra in familias.get(tuple(tuple(norm(x)) for x in t[:-1]), []):
            if otra == fr: continue
            ot = tramos(re.sub(r"\S*[⌘⌥⌃⇧]\S*", " ", otra)); fin_o = norm(ot[-1])[-2:]
            if fin_o and any(contiene(c, fin_o) for c in cs): return True
        return False
    for fr in dict.fromkeys(frases):
        fr = re.sub(r"\S*[⌘⌥⌃⇧]\S*", " ", fr)           # el OCR no lee el símbolo de una tecla («⌘V» sale «9%V»): no cuenta para decidir si el final está
        ts = tramos(fr)
        if not ts: continue
        todas = [w for t in ts for w in norm(t)]
        if len(todas) < 2: continue
        if len(norm(ts[0])) < 2: continue                         # con una sola palabra al principio no se puede saber si la frase está pintada
        ini = norm(ts[0])[:2]
        fin = norm(ts[-1])[-2:] if len(norm(ts[-1])) >= 2 else norm(ts[-1])
        if not any(contiene(c, ini, difuso=False) for c in cs): continue        # no está pintada (una etiqueta de VoiceOver, otra pestaña…)
        vistas += 1
        if not any(contiene(c, fin) for c in cs) and not hermana_completa(fr): problemas.append(f"cortada: «{fr[:80]}» (se ve «{' '.join(ini)}…», falta «…{' '.join(fin)}»)")
    return problemas, vistas


def comprobar_pseudo(lineas, frases, datos):
    """Hallazgos: palabras de 4 o más letras en pantalla que no vienen de ninguna frase registrada ni de los datos permitidos."""
    ok = set()
    for fr in frases:
        for w in norm(fr): ok.add(w)
    permitidas = [norm(d) for d in datos if norm(d)]
    de_datos = {w for p in permitidas for w in p}
    problemas = []
    for (x0, y0, x1, y1, texto) in lineas:
        raras = []
        ws = norm(texto)
        for p in sorted(permitidas, key=len, reverse=True):        # un dato permitido es una frase entera («Micrófono de MacBook Air»): se quita de la línea antes de mirar el resto
            n = len(p)
            for i in range(len(ws) - n + 1):
                if all(parecidas(ws[i + j], p[j]) for j in range(n)): ws = ws[:i] + ws[i + n:]; break
        cortado = bool(re.search(r"(\.{2,}|…|·{2,})\s*$", texto))       # una fila de la lista corta su texto con «…»: la última palabra puede quedar a medias
        for i, w in enumerate(ws):
            if len(w) < 4 or w.isdigit() or w in ok or re.fullmatch(r"\d+(am|pm)", w): continue      # «1:13PM»: la hora, que el OCR pega a la etiqueta de idioma
            if re.fullmatch(r"\d+[a-z]{2}", w): continue                # la misma hora con el sufijo mal leído («12:52DM» por «12:52 PM»)
            if cortado and i == len(ws) - 1 and any(o.startswith(w) and len(o) > len(w) for o in ok | de_datos): continue     # «maña…» por «mañana»
            if w[1:] in ok or w[:-1] in ok: continue                     # un corchete que el OCR leyó como letra («lopen» por «[open»)
            if any(parecidas(w, o) for o in ok if abs(len(o) - len(w)) <= 1): continue
            raras.append(w)
        if raras and "[" not in texto and "]" not in texto and not re.search(r"[•·]{2,}", texto):   # el relleno «···» solo lo pone `pseudo`: una línea que lo trae pasó por L (el OCR le leyó mal el corchete y la palabra)
            problemas.append(f"sin corchetes: «{texto[:80]}» (palabras {', '.join(raras[:4])})")
    return problemas


# ---------------------------------------------------------------- el menú de la barra (P5F3a)
CLAVES_MENU = ["menu.state.missingPermission", "menu.state.ready", "menu.state.preparing", "menu.missingPermission", "menu.tapNotListening", "menu.escNote", "menu.open",
               "menu.copyLast", "menu.pasteLast", "menu.correctLast", "menu.recent", "menu.cleanup", "menu.dataFolder", "menu.quit", "menu.welcome", "menu.updates",
               "engine.short.preparing", "engine.message.preparing", "engine.message.ready", "engine.message.restartingStuck", "engine.message.restartingClosed",
               "engine.message.died", "engine.message.stuck", "engine.message.missingHelper", "engine.message.missingModel", "engine.message.tooManyRestarts", "engine.message.failing", "engine.message.tampered"]


def comprobar_menu(volcado, lang):
    """Cada título del menú volcado (`capturar --menu`) sale de una frase del catálogo del idioma (o es un nombre de apartado con «…»); en pseudo, todo va entre corchetes."""
    cat = leer_catalogo("en" if lang == "pseudo" else lang)
    secciones = [cat[f"section.{s}"][0] + "…" for s in ("library", "dictionary", "style", "settings", "logs")]
    frases = [t for k in CLAVES_MENU for t in cat.get(k, [])]
    patrones = [re.compile("^" + ".+".join(re.escape(x) for x in HUECO.split(f)) + "$") for f in frases]
    problemas, titulos = [], 0
    for ln in open(volcado, encoding="utf8"):
        ln = ln.rstrip("\n").strip()
        if not ln or ln == "—" or ln.startswith("captura "): continue
        ln = re.sub(r"( \[desactivado\])?( ✓)?$", "", ln); ln = re.sub(r" ⌘\S$", "", ln)
        titulos += 1
        if "⟦" in ln: problemas.append(f"pantallas: menú · falta una clave: «{ln}»"); continue
        if lang == "pseudo":
            if not (ln.startswith("[") and ln.rstrip("…").endswith("]")): problemas.append(f"pantallas: menú · sin corchetes: «{ln}»")
            continue
        base = ln
        if base in secciones or any(p.match(base) for p in patrones): continue
        problemas.append(f"pantallas: menú · título que no sale del catálogo de {lang}: «{ln}»")
    return problemas, titulos


def main():
    a = sys.argv[1:]
    if a and a[0] == "menu":
        opt = dict(zip(a[1::2], a[2::2]))
        problemas, n = comprobar_menu(opt["--volcado"], opt.get("--idioma", "es"))
        for p in problemas: print(p)
        print(f"pantallas: resumen del menú · {n} títulos comprobados · {len(problemas)} fuera del idioma")
        return 1 if problemas or n == 0 else 0
    if not a or a[0] not in ("corte", "pseudo"): print(__doc__); return 2
    modo = a[0]; opt = {}
    i = 1
    while i < len(a):
        if a[i].startswith("--") and i + 1 < len(a): opt[a[i][2:]] = a[i + 1]; i += 2
        else: print("argumento desconocido:", a[i]); return 2
    if "ocr" not in opt: print("falta --ocr"); return 2
    lineas = leer_ocr(opt["ocr"])
    if not lineas: print("pantallas: el OCR no leyó nada (¿captura vacía?)"); return 2
    lang = opt.get("idioma", "pseudo" if modo == "pseudo" else "es")
    if "claves" in opt: frases = frases_de_claves(leer_lineas(opt["claves"]), lang)
    elif "frases" in opt: frases = leer_lineas(opt["frases"])
    else: print("falta --claves o --frases"); return 2
    if modo == "corte":
        problemas, vistas = comprobar_corte(lineas, frases)
        for p in problemas: print("pantallas:", p)
        print(f"pantallas: corte · {vistas} frases pintadas comprobadas · {len(problemas)} cortadas")
    else:
        datos = [l for f in opt.get("datos", "").split(",") if f and os.path.isfile(f) for l in leer_lineas(f)]
        # la instrucción de limpieza de fábrica se ve en Estilo y queda en español a propósito (es lo que recibe el modelo): sus palabras no cuentan como «sin traducir».
        if opt.get("texto-ok") and os.path.isfile(opt["texto-ok"]): frases = frases + [open(opt["texto-ok"], encoding="utf8").read()]
        # en pseudo las frases se leen del inglés; los corchetes y los puntos del relleno no cuentan como palabras
        problemas = comprobar_pseudo(lineas, frases, datos)
        for p in problemas: print("pantallas:", p)
        print(f"pantallas: pseudo · {len(lineas)} líneas leídas · {len(problemas)} sin corchetes")
    return 1 if problemas else 0


sys.exit(main())
