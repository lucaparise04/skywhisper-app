#!/usr/bin/env python3
"""Escáner de literales de texto del código (instrumento «0 textos sin traducir»).

Busca en Sources/ los literales con pinta de texto humano (tiene espacio, mayúscula inicial, tilde, ¿ o ¡, y letras) en los archivos que
no son herramientas de desarrollo (Bench*, Migrar, DevControl, Capturas, W2Snapshots, IdiomaPrueba).

  literales.py [--raiz DIR]                 modo estricto (por omisión): cada candidato es un HALLAZGO salvo que vaya dentro de L(…)/L10n.…,
                                            lleve `// i18n:no <motivo>` en su línea o esté en scripts/i18n/permitidos.txt. Exit 1 si hay.
  literales.py --inventario [--salida F]    clasifica cada candidato en visible / interno (con su motivo), 0 sin clasificar, y escribe el
                                            inventario en Markdown (cifras y archivos; nunca datos del usuario). Exit 0 si el total está en rango.
  --todo          ignora scripts/i18n/fase3.txt (los archivos de otros dueños aplazados a la Fase 3) y escanea todo Sources/
  --tope N        tope de marcas «i18n:no» + entradas de permitidos.txt (por omisión 70: el cierre de la Fase 3)
  --permitidos F  otra lista de permitidos (por omisión scripts/i18n/permitidos.txt)
Se ejecuta con `python3 -I` (no importa nada de la carpeta de trabajo).
"""
import collections, os, re, sys

EXCLUIDOS = re.compile(r"/(Bench|DevControl|W2Snapshots|Migrar|Capturas|IdiomaPrueba|ImportDictionary|Migration/)")   # Migration/: el motor de `migrar`, que escribe a la consola (GLOSARIO: no se traduce)
RANGO = (380, 470)


def tokenizar(src):
    """Devuelve ([(linea, texto, columna_inicio_absoluta)], {linea: comentario}). Lee strings con escapes, interpolaciones, raw y multilínea."""
    lits, coment = [], {}
    n, i, linea = len(src), 0, 1

    def scan_codigo(i, linea, fin_en_parentesis):
        """Recorre código desde i. Si fin_en_parentesis, termina en el ')' que cierra la interpolación."""
        prof = 0
        while i < n:
            c = src[i]
            if c == "\n": linea += 1; i += 1; continue
            if c == "/" and src.startswith("//", i):
                j = src.find("\n", i); j = n if j < 0 else j
                coment[linea] = coment.get(linea, "") + src[i:j]; i = j; continue
            if c == "/" and src.startswith("/*", i):
                j = src.find("*/", i + 2); j = n if j < 0 else j + 2
                coment[linea] = coment.get(linea, "") + src[i:j].replace("\n", " "); linea += src.count("\n", i, j); i = j; continue
            if fin_en_parentesis:
                if c == "(": prof += 1
                elif c == ")":
                    if prof == 0: return i + 1, linea
                    prof -= 1
            if c == "#" or c == '"':
                m = re.compile(r'(#*)(""")|(#*)(")').match(src, i)
                if m and (c == '"' or src.startswith('#"', i) or src.startswith('#"""', i) or re.match(r'#+"', src[i:i+6])):
                    i, linea = leer_string(i, linea); continue
            i += 1
        return i, linea

    def leer_string(i, linea):
        m = re.compile(r'(#*)("""|")').match(src, i)
        hashes, comilla = len(m.group(1)), m.group(2)
        i = m.end(); inicio = linea; partes = []; cierre = comilla + "#" * hashes; esc = "\\" + "#" * hashes
        while i < n:
            if src.startswith(esc + "(", i):
                partes.append("{}"); i, linea = scan_codigo(i + len(esc) + 1, linea, True); continue
            if hashes == 0 and src[i] == "\\" and i + 1 < n:
                partes.append(src[i:i + 2]); linea += src[i + 1] == "\n"; i += 2; continue
            if src.startswith(cierre, i):
                i += len(cierre); break
            if src[i] == "\n": linea += 1
            partes.append(src[i]); i += 1
        lits.append((inicio, "".join(partes), m.start()))
        return i, linea

    scan_codigo(0, 1, False)
    return lits, coment


def candidato(t):
    """Una palabra suelta con mayúscula inicial («Cancelar», «Ajustes», «Listo») también es texto de pantalla: la F1 la dejaba pasar por parecer un identificador (hallazgo de la F2).
    Un literal de solo signos o de una sola letra («¿», «¡», «ñ») no lo es: va a un teclado o a una comparación, no a una frase."""
    if len(re.findall(r"[^\W\d_]", t)) <= 1: return False
    if re.fullmatch(r"[dMyHhmsEaSZzLe .,:/-]+", re.sub(r"'[^']*'", "", t)): return False     # plantilla de fecha («EEEE d 'de' MMMM»), no texto
    if re.fullmatch(r"[A-ZÁÉÍÓÚÑ][a-záéíóúñ]{2,}", t): return True
    return candidato_frase(t)


def candidato_frase(t):
    """Letras, y espacio / mayúscula inicial / tilde, y no ruta ni identificador. Distinto de la semilla spikes/i18n/literales.py, que quitaba los
    espacios antes de mirar si era un identificador y por eso dejaba pasar «Hola mundo» y cualquier frase sin tilde (hallazgo del control negativo)."""
    return bool(re.search(r"[A-Za-zÁ-ú]{3}", t) and (" " in t or re.match(r"[A-ZÁÉÍÓÚÑ¿¡]", t) or re.search(r"[áéíóúñ¿¡]", t))
                and not re.match(r"^[\w./:%-]+$", t)) or bool(re.search(r"[áéíóúñ¿¡]", t))


SQL = re.compile(r"\b(OR IGNORE|SELECT|INSERT|UPDATE|DELETE|CREATE|ALTER|DROP|PRAGMA|WHERE|VALUES|FROM|JOIN|ORDER BY|GROUP BY|BEGIN IMMEDIATE|COMMIT|ROLLBACK)\b")
LOG = re.compile(r"\b(log\(|Log\.|logger|Logger|NSLog|print\(|fputs|debugPrint|os_log|fatalError|precondition|assert|\.log\()")
FORKEY = re.compile(r"forKey:|environment\[|\.value\(for|userInfo|NSLocalizedFailureReason|Decodable|CodingKeys")


def en_llamada_de_registro(antes):
    """¿El literal que viene justo después de `antes` va DENTRO de los paréntesis de una llamada de registro o consola (`print(`, `Log.x(`, `fatalError(`…)?
    Se decide por el literal y no por la línea entera: un texto de pantalla escrito al lado de un `print("x")` en la misma línea ya no se salva."""
    limpio = re.sub(r'"(?:[^"\\]|\\.)*"', '""', antes)      # los paréntesis dentro de otros literales no cuentan
    for m in LOG.finditer(limpio):
        i = limpio.find("(", m.start())
        if i < 0: continue
        prof = 0
        for c in limpio[i:]:
            if c == "(": prof += 1
            elif c == ")": prof -= 1
        if prof > 0: return True
    return False


def clasificar(lit, linea_txt, col_en_linea):
    """(clase, motivo): 'interno' con su motivo o 'visible'."""
    antes = linea_txt[:col_en_linea]
    if SQL.search(lit): return "interno", "SQL"
    if linea_txt.count('"') >= 8 and re.search(r'"\s*,\s*"', linea_txt) and not re.search(r'"\s*:\s*"', linea_txt) and not re.search(r"\b(Text|Label|Button|Toggle|Picker)\(", linea_txt): return "interno", "lista de datos (varias cadenas en un arreglo)"
    if en_llamada_de_registro(antes): return "interno", "registro o consola"
    if FORKEY.search(linea_txt): return "interno", "clave o dato interno"
    if re.search(r"\[\s*$", antes) and re.match(r'"[^"]*"\s*\]', linea_txt[col_en_linea:]): return "interno", "clave de diccionario"
    if re.match(r'"[^"]*"\s*:\s', linea_txt[col_en_linea:]) and not re.search(r"\b(Text|Label|Button|title|help)\b", antes): return "interno", "clave de diccionario"
    return "visible", "llega a la pantalla o a un diálogo (por revisar en la Fase 2)"


def criterio_semilla(t):
    """El criterio de spikes/i18n/literales.py (quitaba los espacios antes de mirar si era un identificador): sirve para comparar con la cifra del plano."""
    return bool(re.search(r"[A-Za-zÁ-ú]{3}", t) and (" " in t or re.match(r"[A-ZÁÉÍÓÚÑ¿¡]", t) or re.search(r"[áéíóúñ¿¡]", t))
                and not re.match(r"^[\w./:%-]+$", t.replace(" ", ""))) or bool(re.search(r"[áéíóúñ¿¡]", t))


def dentro_de_L(antes):
    return bool(re.search(r"(?<![\w.])L\(\s*$", antes) or re.search(r"\bL10n\.\w+\(\s*$", antes))


def cargar_aplazados(ruta):
    """Archivos de otros dueños que se migran en otra fase: scripts/i18n/fase3.txt, uno por línea, con su motivo tras «|». La Fase 3 lo vacía."""
    out = {}
    if not os.path.isfile(ruta): return out
    for ln in open(ruta, encoding="utf8"):
        ln = ln.strip()
        if not ln or ln.startswith("#"): continue
        f, _, motivo = ln.partition("|")
        out[f.strip()] = motivo.strip()
    return out


def cargar_permitidos(ruta):
    lit, claves = set(), set()
    if not os.path.isfile(ruta): return lit, claves
    for ln in open(ruta, encoding="utf8"):
        ln = ln.rstrip("\n")
        if not ln.strip() or ln.lstrip().startswith("#"): continue
        tipo, _, resto = ln.partition(":")
        campo, _, motivo = resto.partition("|")
        if not motivo.strip(): print(f"permitidos.txt: línea sin motivo: {ln}", file=sys.stderr); sys.exit(2)
        (lit if tipo.strip() == "literal" else claves).add(campo.strip())
    return lit, claves


def escanear(raiz, permitidos, aplazados=None):
    """[(archivo, linea, literal, estado)] estado ∈ en_L | marcado:<motivo> | permitido | candidato."""
    res = []
    for d in ("SkyWhisper", "SkyWhisperCore", "SkyWhisperPlatform"):
        base = os.path.join(raiz, "Sources", d)
        for r, _, fs in sorted(os.walk(base)):
            for f in sorted(fs):
                p = os.path.join(r, f)
                if not f.endswith(".swift") or EXCLUIDOS.search(p): continue
                if aplazados and os.path.relpath(p, raiz) in aplazados: continue
                src = open(p, encoding="utf8").read(); lineas = src.split("\n")
                lits, coment = tokenizar(src)
                # `// i18n:no-archivo <motivo>` en las 20 primeras líneas: el archivo no enseña nada en pantalla (SQL, prompts del modelo, listas de frases
                # del motor, errores de consola). Cuenta como UNA marca y sale en la lista del cierre (quien revisa la lista).
                fm = next((re.search(r"i18n:no-archivo\s*(.*)", c) for l, c in sorted(coment.items()) if l <= 20 and "i18n:no-archivo" in c), None)
                if fm and not fm.group(1).strip(): print(f"{os.path.relpath(p, raiz)}: «i18n:no-archivo» sin motivo", file=sys.stderr); fm = None
                # columna dentro de su línea
                starts = [0]
                for ln in lineas: starts.append(starts[-1] + len(ln) + 1)
                for (ln_no, texto, off) in lits:
                    if not candidato(texto): continue
                    idx = max(0, min(len(lineas) - 1, ln_no - 1)); col = off - starts[idx]
                    linea_txt = lineas[idx]
                    m = re.search(r"i18n:no\s*(.*)", coment.get(ln_no, ""))
                    if dentro_de_L(linea_txt[:max(col, 0)]): estado = "en_L"
                    elif fm: estado = "marcado:archivo: " + fm.group(1).strip()
                    elif m and m.group(1).strip(): estado = "marcado:" + m.group(1).strip()
                    elif texto in permitidos: estado = "permitido"
                    else: estado = "candidato"
                    if m and not m.group(1).strip():
                        print(f"{os.path.relpath(p, raiz)}:{ln_no}: «i18n:no» sin motivo", file=sys.stderr); estado = "candidato"
                    res.append((os.path.relpath(p, raiz), ln_no, texto, estado, linea_txt, max(col, 0)))
    return res


def main():
    a = sys.argv[1:]; raiz, inv, salida = ".", False, None; todo = False; tope = 70
    perm = None
    i = 0
    while i < len(a):
        if a[i] == "--raiz": raiz = a[i + 1]; i += 1
        elif a[i] == "--inventario": inv = True
        elif a[i] == "--salida": salida = a[i + 1]; i += 1
        elif a[i] == "--permitidos": perm = a[i + 1]; i += 1
        elif a[i] == "--marcas": pass            # lista las marcas al final (se revisan)
        elif a[i] == "--todo": todo = True          # ignora fase3.txt: todo Sources/
        elif a[i] == "--tope": tope = int(a[i + 1]); i += 1
        else: raiz = a[i]
        i += 1
    raiz = os.path.abspath(raiz)
    perm = perm or os.path.join(raiz, "scripts/i18n/permitidos.txt")
    lit_ok, claves_ok = cargar_permitidos(perm)
    aplazados = {} if (inv or todo) else cargar_aplazados(os.path.join(raiz, "scripts/i18n/fase3.txt"))
    res = escanear(raiz, lit_ok, aplazados)
    if not inv:
        # SQL y registro/consola se reconocen por su contexto (no llevan marca): el cierre dice cuántos fueron.
        auto = collections.Counter()
        malos = []
        for r in res:
            if r[3] != "candidato": continue
            cl, mot = clasificar(r[2], r[4], r[5])
            if cl == "interno" and mot in ("SQL", "registro o consola"): auto[mot] += 1
            else: malos.append(r)
        for f, ln, t, _, _, _ in malos: print(f"{f}:{ln}: texto sin traducir: «{t[:70]}»")
        marcas = {(r[0], 0 if r[3].startswith("marcado:archivo:") else r[1]) for r in res if r[3].startswith("marcado:")}   # una marca = una línea «// i18n:no motivo» o un archivo «i18n:no-archivo»
        permitidas = len(lit_ok) + len(claves_ok)
        total = len(marcas) + permitidas
        por_archivo = collections.Counter(f for f, _ in marcas)
        if "--marcas" in a:
            for f, _ in sorted(marcas): print(f"marca: {f}{' (archivo entero)' if (f, 0) in marcas else ''}")
        print(f"literales: {len(malos)} hallazgos · {len(marcas)} marcas «i18n:no» en {len(por_archivo)} archivos + {permitidas} entradas de permitidos.txt = {total} (tope {tope})"
              f" · {sum(auto.values())} internos por contexto ({', '.join(f'{k}: {v}' for k, v in sorted(auto.items())) or 'ninguno'})"
              f" · {sum(1 for r in res if r[3]=='en_L')} dentro de L(…) · {len(aplazados)} archivos aplazados a la Fase 3 (scripts/i18n/fase3.txt)")
        if total > tope: print(f"literales: FALLA — {total} marcas y permitidos superan el tope de {tope}")
        return 1 if (malos or total > tope) else 0
    # inventario
    por_clase = collections.Counter(); por_motivo = collections.Counter(); por_archivo = collections.defaultdict(lambda: collections.Counter())
    for f, ln, t, est, linea_txt, col in res:
        if est == "en_L": continue
        if est.startswith("marcado:"): cl, mot = "interno", "marcado en el código: " + est[8:]
        elif est == "permitido": cl, mot = "interno", "en permitidos.txt"
        else: cl, mot = clasificar(t, linea_txt, col)
        por_clase[cl] += 1; por_motivo[(cl, mot)] += 1; por_archivo[f][cl] += 1
    total = sum(por_clase.values()); sin = total - por_clase["visible"] - por_clase["interno"]
    distintos = len({r[2] for r in res if r[3] != "en_L"})
    dentro = "dentro" if RANGO[0] <= total <= RANGO[1] else "fuera"
    semilla = sum(1 for r in res if r[3] != "en_L" and criterio_semilla(r[2]))
    lineas = ["# Inventario de textos candidatos", "",
              "> Generado por `scripts/i18n/literales.py --inventario`. Solo cifras y archivos; ningún dato del usuario. Es una **cota alta**: el escáner",
              "> clasifica por heurística (SQL, registro, claves) y la Fase 2 revisa cada «visible» al migrarlo.", "",
              f"- Candidatos: **{total}** en **{len(por_archivo)}** archivos ({distintos} distintos). Rango del plano {RANGO[0]}–{RANGO[1]}: **{dentro}**.",
              f"- Con el criterio de la semilla (`spikes/i18n/literales.py`, que quita los espacios antes de descartar identificadores y por eso pierde las frases sin tilde, como «Editar palabra»): **{semilla}**. El de este escáner no las pierde.",
              f"- **visible**: {por_clase['visible']} · **interno**: {por_clase['interno']} · **sin clasificar**: {sin}", "",
              "## Por motivo", "", "| clase | motivo | candidatos |", "|---|---|---|"]
    for (cl, mot), n in sorted(por_motivo.items(), key=lambda x: (x[0][0] != "visible", -x[1])): lineas.append(f"| {cl} | {mot} | {n} |")
    lineas += ["", "## Por archivo", "", "| archivo | visible | interno |", "|---|---|---|"]
    for f, c in sorted(por_archivo.items(), key=lambda x: -(x[1]['visible'] + x[1]['interno'])): lineas.append(f"| `{f}` | {c['visible']} | {c['interno']} |")
    texto = "\n".join(lineas) + "\n"
    if salida: open(salida, "w", encoding="utf8").write(texto)
    print(f"inventario: {total} candidatos en {len(por_archivo)} archivos ({distintos} distintos) · visible {por_clase['visible']} · interno {por_clase['interno']} · sin clasificar {sin}")
    print(f"rango del plano {RANGO[0]}–{RANGO[1]}: {'dentro' if RANGO[0] <= total <= RANGO[1] else 'FUERA'} · con el criterio de la semilla: {semilla}")
    return 1 if sin else 0


sys.exit(main())
