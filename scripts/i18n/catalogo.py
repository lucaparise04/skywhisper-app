#!/usr/bin/env python3
"""Catálogo de textos: mismas claves y mismos marcadores de formato en es, en e it; ninguna vacía; ninguna del en/it idéntica al español
salvo las de scripts/i18n/permitidos.txt; plurales completos; el glosario aplicado.  Exit 1 si hay problemas.
  catalogo.py [--recursos DIR] [--fuentes DIR] [--permitidos F] [--glosario F] [--dinamicas F]
      (DIR = carpeta con es.lproj, en.lproj, it.lproj; por omisión la del repo)
Además: en cada plural, `one` ≠ `other` en es, en e it (salvo los de permitidos.txt con `plural:`), y cada `L("clave")`,
`Lcount("clave", n)`, `L10n.string/lookup/counted("clave")` escrito en Sources/ existe en las tres tablas. Las claves armadas al ejecutar
(`L("logs.msg.\\(x)")`) se listan en scripts/i18n/claves-dinamicas.txt y se comprueban por su prefijo.
Se ejecuta con `python3 -I`."""
import os, plistlib, re, subprocess, sys

IDIOMAS = ["es", "en", "it"]
CONV = re.compile(r"%(?:(\d+)\$)?[-+ 0#]*\d*(?:\.\d+)?(?:ll|l|h)?([@dDuUxXfeEgGcCsSp])")
PLURALES = {"es": {"one", "other"}, "en": {"one", "other"}, "it": {"one", "other"}}


def marcadores(s):
    """Multiconjunto de conversiones (posicionales ordenadas por posición); `%%` no cuenta; ll/l/h y D→d se normalizan."""
    s = s.replace("%%", "")
    out = []
    for m in CONV.finditer(s):
        t = m.group(2); t = "d" if t in "dDuU" else t
        out.append((int(m.group(1) or 0), t))
    return sorted(out) if any(p for p, _ in out) else sorted(t for _, t in out)


def leer_strings(ruta, problemas):
    """Lee un .strings con su propio lector (detecta claves duplicadas, que plutil deja pasar). Devuelve {clave: valor}."""
    r = subprocess.run(["/usr/bin/plutil", "-lint", ruta], capture_output=True, text=True)
    if r.returncode != 0: problemas.append(f"{ruta}: sintaxis inválida ({r.stdout.strip() or r.stderr.strip()})")
    src = open(ruta, encoding="utf8").read()
    src = re.sub(r"/\*.*?\*/", "", src, flags=re.S); src = re.sub(r"^\s*//.*$", "", src, flags=re.M)
    out = {}
    for m in re.finditer(r'"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;', src):
        k, v = m.group(1), m.group(2).replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")
        if k in out: problemas.append(f"{ruta}: clave duplicada «{k}»")
        out[k] = v
    return out


def cargar(recursos, problemas):
    """{(tabla, clave): {idioma: [textos]}}; para un plural, los textos son los de sus variantes (one, other…)."""
    cat, tablas = {}, {}
    for lang in IDIOMAS:
        d = os.path.join(recursos, f"{lang}.lproj")
        if not os.path.isdir(d): problemas.append(f"falta la carpeta {lang}.lproj"); continue
        for f in sorted(os.listdir(d)):
            tabla, ext = os.path.splitext(f); ruta = os.path.join(d, f)
            if ext == ".strings":
                for k, v in leer_strings(ruta, problemas).items(): cat.setdefault((tabla, k), {})[lang] = {"tipo": "texto", "valor": v}
                tablas.setdefault(tabla, set()).add(lang)
            elif ext == ".stringsdict":
                try: data = plistlib.load(open(ruta, "rb"))
                except Exception as e: problemas.append(f"{ruta}: no se lee ({e})"); continue
                for k, d2 in data.items():
                    cat.setdefault((tabla, k), {})[lang] = {"tipo": "plural", "valor": d2}
                tablas.setdefault(tabla, set()).add(lang)
    return cat, tablas


def permitidos(ruta):
    claves = set()
    if os.path.isfile(ruta):
        for ln in open(ruta, encoding="utf8"):
            if ln.startswith("clave:"): claves.add(ln[6:].split("|")[0].strip())
    return claves


def glosario_prohibidas(ruta):
    """Columna «Prohibido en italiano» de docs/i18n/GLOSARIO.md → lista de variantes."""
    if not os.path.isfile(ruta): return []
    out = []
    for ln in open(ruta, encoding="utf8"):
        c = [x.strip() for x in ln.strip().strip("|").split("|")]
        if len(c) >= 5 and not set(ln.strip()) <= set("|-: ") and c[0].lower() != "español" and c[4] not in ("", "—", "-"):
            out += [v.strip().strip("`").lower() for v in c[4].split(",") if v.strip()]
    return out


def plurales_iguales(ruta):
    """Líneas `plural: <tabla.clave>@<idioma> | <motivo>` de permitidos.txt: plurales cuya forma `one` y `other` son la misma a propósito."""
    out = set()
    if os.path.isfile(ruta):
        for ln in open(ruta, encoding="utf8"):
            if ln.startswith("plural:"): out.add(ln[7:].split("|")[0].strip())
    return out


# --- claves escritas en el código ---------------------------------------------------------------------------------------------------------
LLAMADA = re.compile(r"(?<![\w.])(?:L|Lcount|L10n\.(?:string|lookup|counted))\(")
CLAVE = re.compile(r"[a-z][a-z0-9]*(?:\.[A-Za-z0-9_]+)+")


def sin_comentarios(src):
    """El código sin comentarios (`//`, `///`, `/* */`), dejando las cadenas como están y el número de líneas igual."""
    out, i, n = [], 0, len(src)
    while i < n:
        c = src[i]
        if c == '"':
            j = i + 1
            while j < n and src[j] != '"':
                j += 2 if src[j] == "\\" else 1
            out.append(src[i:j + 1]); i = j + 1
        elif src.startswith("//", i):
            j = src.find("\n", i); i = n if j < 0 else j
        elif src.startswith("/*", i):
            j = src.find("*/", i + 2); j = n if j < 0 else j + 2
            out.append("\n" * src.count("\n", i, j)); i = j
        else:
            out.append(c); i += 1
    return "".join(out)


def primer_argumento(src, i):
    """El texto del primer argumento de una llamada cuyo «(» acaba justo antes de `i` (hasta la coma de primer nivel o el «)» que la cierra)."""
    prof, j, n = 0, i, len(src)
    while j < n:
        c = src[j]
        if c == '"':
            j += 1
            while j < n and src[j] != '"':
                if src[j] == "\\" and src.startswith("(", j + 1):      # interpolación: se salta hasta su «)»
                    d = 0; j += 1
                    while j < n:
                        if src[j] == "(": d += 1
                        elif src[j] == ")":
                            d -= 1
                            if d == 0: break
                        j += 1
                j += 2 if src[j] == "\\" else 1
        elif c in "([{": prof += 1
        elif c in ")]}":
            if prof == 0: break
            prof -= 1
        elif c == "," and prof == 0: break
        j += 1
    return src[i:j]


def claves_del_codigo(fuentes):
    """([(archivo, línea, clave)], [(archivo, línea, prefijo)]): las claves literales y las armadas con una interpolación (su prefijo fijo)."""
    fijas, dinamicas = [], []
    for r, _, fs in sorted(os.walk(fuentes)):
        for f in sorted(fs):
            if not f.endswith(".swift"): continue
            ruta = os.path.join(r, f); src = sin_comentarios(open(ruta, encoding="utf8").read())
            for m in LLAMADA.finditer(src):
                arg = primer_argumento(src, m.end()); linea = src.count("\n", 0, m.start()) + 1
                for lit in re.finditer(r'"((?:[^"\\]|\\.)*)"', arg):
                    t = lit.group(1)
                    if "\\(" in t: dinamicas.append((ruta, linea, t.split("\\(")[0]))
                    elif CLAVE.fullmatch(t): fijas.append((ruta, linea, t))
    return fijas, dinamicas


def leer_dinamicas(ruta):
    out = {}
    if os.path.isfile(ruta):
        for ln in open(ruta, encoding="utf8"):
            if ln.strip() and not ln.lstrip().startswith("#"):
                pre, _, motivo = ln.partition("|")
                if not motivo.strip(): print(f"claves-dinamicas.txt: línea sin motivo: {ln.strip()}", file=sys.stderr); sys.exit(2)
                out[pre.strip()] = motivo.strip()
    return out


CUENTA = {}


def verificar_codigo(cat, fuentes, dinamicas_ruta):
    problemas = []
    if not os.path.isdir(fuentes): return problemas
    existentes = {k for (_, k) in cat}
    fijas, dinamicas = claves_del_codigo(fuentes); declaradas = leer_dinamicas(dinamicas_ruta); vistos = set()
    CUENTA.update(llamadas=len(fijas), distintas=len({k for _, _, k in fijas}), dinamicas=len(dinamicas))
    for ruta, linea, k in fijas:
        if k not in existentes: problemas.append(f"{os.path.relpath(ruta)}:{linea}: la clave «{k}» no existe en ninguna tabla (saldría ⟦{k}⟧ en pantalla)")
    for ruta, linea, pre in dinamicas:
        vistos.add(pre)
        if pre not in declaradas: problemas.append(f"{os.path.relpath(ruta)}:{linea}: clave armada al ejecutar con el prefijo «{pre}» sin declarar en scripts/i18n/claves-dinamicas.txt")
    for pre in declaradas:
        if pre not in vistos: problemas.append(f"claves-dinamicas.txt: el prefijo «{pre}» ya no se usa en el código")
        elif not any(k.startswith(pre) for k in existentes): problemas.append(f"claves-dinamicas.txt: ninguna clave de las tablas empieza por «{pre}»")
    return problemas


def textos(entrada):
    if entrada["tipo"] == "texto": return [entrada["valor"]]
    d = entrada["valor"]; out = [d.get("NSStringLocalizedFormatKey", "")]
    for k, v in d.items():
        if isinstance(v, dict): out += [x for kk, x in v.items() if kk in ("zero", "one", "two", "few", "many", "other")]
    return out


def verificar(recursos, perm, glosario, fuentes=None, dinamicas=None):
    problemas = []; cat, tablas = cargar(recursos, problemas); ok_igual = permitidos(perm); iguales = plurales_iguales(perm)
    for tabla, langs in sorted(tablas.items()):
        if langs != set(IDIOMAS): problemas.append(f"la tabla {tabla} falta en: {', '.join(sorted(set(IDIOMAS) - langs))}")
    for (tabla, k), por in sorted(cat.items()):
        if not k.lower().startswith(tabla.lower() + "."): problemas.append(f"{tabla}: la clave «{k}» no empieza por «{tabla.lower()}.» (L la buscaría en otra tabla)")
        for lang in IDIOMAS:
            if lang not in por: problemas.append(f"{tabla}/{k}: falta en {lang}"); continue
            e = por[lang]
            for t in textos(e):
                if not t.strip(): problemas.append(f"{tabla}/{k}: vacía en {lang}")
                if "⟦" in t or "⟧" in t: problemas.append(f"{tabla}/{k}: lleva ⟦ ⟧ en {lang}")
            if e["tipo"] == "plural":
                d = e["valor"]; fmt = d.get("NSStringLocalizedFormatKey", "")
                for var in re.findall(r"%#@(\w+)@", fmt):
                    sub = d.get(var)
                    if not isinstance(sub, dict): problemas.append(f"{tabla}/{k}: variable de plural «{var}» sin definir en {lang}"); continue
                    falta = PLURALES[lang] - set(sub)
                    if falta: problemas.append(f"{tabla}/{k}: plural de {lang} sin {', '.join(sorted(falta))}")
                    elif sub["one"] == sub["other"] and f"{tabla.lower()}.{k.split('.', 1)[-1]}@{lang}" not in iguales and f"{k}@{lang}" not in iguales:
                        problemas.append(f"{tabla}/{k}: en {lang} «one» y «other» son iguales (si la palabra no cambia con el número, va en permitidos.txt con `plural:` y su motivo)")
        if all(l in por for l in IDIOMAS):
            if len({por[l]["tipo"] for l in IDIOMAS}) > 1: problemas.append(f"{tabla}/{k}: es plural en unos idiomas y texto en otros")
            ref = [marcadores(t) for t in textos(por["es"])]
            for lang in ("en", "it"):
                ms = [marcadores(t) for t in textos(por[lang])]
                if por[lang]["tipo"] == "texto" and ms != ref: problemas.append(f"{tabla}/{k}: marcadores de {lang} {ms[0]} ≠ es {ref[0]}")
                elif por[lang]["tipo"] == "plural" and any(m not in ref for m in ms): problemas.append(f"{tabla}/{k}: marcadores de un plural de {lang} que no están en es")
                if textos(por[lang]) == textos(por["es"]) and f"{tabla.lower()}.{k.split('.',1)[-1]}" not in ok_igual and k not in ok_igual:
                    problemas.append(f"{tabla}/{k}: el texto de {lang} es idéntico al español (si es un nombre propio o un cognado, va en permitidos.txt con su motivo)")
    for v in glosario_prohibidas(glosario):
        for (tabla, k), por in cat.items():
            if "it" in por and any(re.search(r"\b" + re.escape(v) + r"\b", t.lower()) for t in textos(por["it"])): problemas.append(f"{tabla}/{k}: el italiano usa «{v}», prohibido por el glosario")
    if fuentes: problemas += verificar_codigo(cat, fuentes, dinamicas)
    return problemas, cat


def main():
    a = sys.argv[1:]; raiz = os.getcwd()
    recursos = os.path.join(raiz, "Sources/SkyWhisperCore/Resources"); perm = os.path.join(raiz, "scripts/i18n/permitidos.txt"); glos = os.path.join(raiz, "docs/i18n/GLOSARIO.md")
    fuentes = os.path.join(raiz, "Sources"); dinam = os.path.join(raiz, "scripts/i18n/claves-dinamicas.txt")
    i = 0
    while i < len(a):
        if a[i] == "--recursos": recursos = a[i + 1]
        elif a[i] == "--permitidos": perm = a[i + 1]
        elif a[i] == "--glosario": glos = a[i + 1]
        elif a[i] == "--fuentes": fuentes = a[i + 1]
        elif a[i] == "--dinamicas": dinam = a[i + 1]
        else: print("opción desconocida:", a[i]); return 2
        i += 2
    problemas, cat = verificar(recursos, perm, glos, fuentes, dinam)
    for p in problemas: print("catálogo:", p)
    codigo = f" · código: {CUENTA['llamadas']} llamadas con {CUENTA['distintas']} claves y {CUENTA['dinamicas']} armadas al ejecutar" if CUENTA else ""
    print(f"catálogo: {len(cat)} claves × {len(IDIOMAS)} idiomas{codigo} · {len(problemas)} problemas")
    return 1 if problemas else 0


sys.exit(main())
