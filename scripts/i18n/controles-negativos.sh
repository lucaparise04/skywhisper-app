#!/bin/zsh
# Controles negativos del instrumento i18n: cada comprobación tiene que FALLAR cuando se le planta el defecto, y pasar sin él.
# Uso: scripts/i18n/controles-negativos.sh [<ruta.app>] [--pruebas]
#   <ruta.app>   (b) el .app sin su paquete de recursos sale con exit 1
#   --pruebas    (a) en una copia sin it.lproj, `swift test --filter I18n` falla (compila la copia: unos 2–4 min)
# Trabaja en .tmp/<fase>/neg (se borra al terminar). Exit 0 si TODOS los controles se comportan como se espera.
set -e; setopt null_glob
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; cd "$RAIZ"
APP=""; PRUEBAS=""; for a in "$@"; do case "$a" in --pruebas) PRUEBAS=1 ;; *) APP="$a" ;; esac; done
N="$RAIZ/.tmp/${RAIZ:t}/neg"; rm -rf "$N"; mkdir -p "$N"; V=scripts/i18n/verificar.sh
malos=0; ok() { echo "  ✓ $1"; }; mal() { echo "  ✗ $1"; malos=$((malos+1)); }
# espera(<nombre>, <exit esperado>, <comando…>)
espera() { local nombre="$1" quiero="$2"; shift 2; local out rc; out="$("$@" 2>&1)" && rc=0 || rc=$?
  if [ "$rc" = "$quiero" ]; then ok "$nombre → exit $rc"; else mal "$nombre → exit $rc, se esperaba $quiero"; print -r -- "$out" | tail -4 | sed 's/^/      /'; fi; LAST="$out"; }

echo "(c) literales"
mkdir -p "$N/lit/Sources/SkyWhisper"
print -r -- 'import SwiftUI
struct Prueba: View { var body: some View { Text("Hola mundo") } }' > "$N/lit/Sources/SkyWhisper/Prueba.swift"
espera "Text(\"Hola mundo\") plantado" 1 $V literales --raiz "$N/lit"
print -r -- "$LAST" | grep -q 'Sources/SkyWhisper/Prueba.swift:2:' && ok "nombra archivo y línea (Prueba.swift:2)" || mal "no nombra archivo y línea"
print -r -- 'import SwiftUI
struct Prueba: View { var body: some View { Text("Hola mundo") /* i18n:no prueba */ } }' > "$N/lit/Sources/SkyWhisper/Prueba.swift"
espera "con // i18n:no <motivo> en la línea" 0 $V literales --raiz "$N/lit"
print -r -- 'struct Prueba { let t = "Hola mundo" // i18n:no prueba
}' > "$N/lit/Sources/SkyWhisper/Prueba.swift"
espera "con comentario de línea // i18n:no prueba" 0 $V literales --raiz "$N/lit"
print -r -- 'struct Prueba { let t = "Hola mundo" // i18n:no
}' > "$N/lit/Sources/SkyWhisper/Prueba.swift"
espera "marca sin motivo no vale" 1 $V literales --raiz "$N/lit"
print -r -- 'struct Prueba { let t = L("Hola mundo") }' > "$N/lit/Sources/SkyWhisper/Prueba.swift"
espera "dentro de L(…) pasa" 0 $V literales --raiz "$N/lit"
print -r -- 'struct Prueba { let t = "Hola mundo" }' > "$N/lit/Sources/SkyWhisper/Prueba.swift"
print -r -- 'literal: Hola mundo | prueba del control' > "$N/permitidos.txt"
espera "en permitidos.txt (con motivo) pasa" 0 python3 -I scripts/i18n/literales.py --raiz "$N/lit" --permitidos "$N/permitidos.txt"
print -r -- 'struct Prueba { let t = "Hola \(1 + 1) mundo"; let u = "https://x.es/a//b" }' > "$N/lit/Sources/SkyWhisper/Prueba.swift"
espera "interpolación y «//» dentro de un string se leen bien (1 hallazgo, no 0 ni 2)" 1 $V literales --raiz "$N/lit"
print -r -- "$LAST" | grep -q ' 1 hallazgos' && ok "exactamente 1 hallazgo" || mal "la cuenta de hallazgos no es 1"

echo "(d) catálogo"
R=Sources/SkyWhisperCore/Resources
espera "catálogo sin tocar" 0 $V catalogo
muta() { rm -rf "$N/rec"; cp -R "$R" "$N/rec"; }
muta; sed -i '' '/"section.logs"/d' "$N/rec/it.lproj/Section.strings"
espera "mutación 1: quitar una clave del italiano" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Libreria"/"Libreria %d"/' "$N/rec/it.lproj/Section.strings"
espera "mutación 2: un %d de más en el italiano" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Dizionario"/"Diccionario"/' "$N/rec/it.lproj/Section.strings"
espera "mutación 3: el español en el italiano" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Home";$/"Pagina iniziale";/' "$N/rec/it.lproj/Section.strings"
espera "mutación 4 (glosario): una variante prohibida en el italiano" 1 $V catalogo --recursos "$N/rec"
muta; rm "$N/rec/it.lproj/Home.stringsdict"
espera "mutación 5: falta una tabla entera en el italiano" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' '/<key>one<\/key>/,+1d' "$N/rec/it.lproj/Home.stringsdict"
espera "mutación 6: plural del italiano sin «one»" 1 $V catalogo --recursos "$N/rec"

# Fase 2: lo mismo sobre el catálogo COMPLETO (las mutaciones caen en tablas grandes, no solo en Section y Home)
muta; sed -i '' '/"dictionary.error.emptyWord"/d' "$N/rec/it.lproj/Dictionary.strings"
espera "mutación 7: quitar una clave del Diccionario en el italiano" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Tus datos"/"Tus datos %@"/; s/"Your data"/"Your data %@"/' "$N/rec/it.lproj/Settings.strings" "$N/rec/en.lproj/Settings.strings"; sed -i '' 's/"I tuoi dati"/"I tuoi dati %d"/' "$N/rec/it.lproj/Settings.strings"
espera "mutación 8: un marcador distinto en Ajustes (%d frente a ninguno)" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Parola o nome"/"Palabra o nombre"/' "$N/rec/it.lproj/Dictionary.strings"
espera "mutación 9: el español en el italiano del Diccionario" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Stile per tipo di app"/"Preferenze per tipo di app"/' "$N/rec/it.lproj/Catstyle.strings"
espera "mutación 10 (glosario): «Preferenze» en el italiano de F3b" 1 $V catalogo --recursos "$N/rec"
# P5F3a: las tablas nuevas (bienvenida, menú, Inicio, Registros), y que el aviso nombre la clave y el idioma
muta; sed -i '' '/"welcome.keyTitle"/d' "$N/rec/it.lproj/Welcome.strings"
espera "mutación 11: quitar una clave de la tabla Welcome en el italiano" 1 $V catalogo --recursos "$N/rec"
print -r -- "$LAST" | grep -q 'Welcome/welcome.keyTitle: falta en it' && ok "nombra la clave y el idioma (welcome.keyTitle · it)" || mal "no nombra la clave y el idioma"
muta; sed -i '' 's/"Passo %1$lld di %2$lld"/"Passo %1$lld di %2$@"/' "$N/rec/it.lproj/Welcome.strings"
espera "mutación 12: un marcador distinto en la bienvenida («Paso N de M»)" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Apri SkyWhisper"/"Abrir SkyWhisper"/' "$N/rec/it.lproj/Menu.strings"
espera "mutación 13: el menú de la barra en español dentro del italiano" 1 $V catalogo --recursos "$N/rec"
muta; sed -i '' 's/"Dettatura incollata"/"Dictado pegado"/' "$N/rec/it.lproj/Logs.strings"
espera "mutación 14: una frase de Registros en español dentro del italiano" 1 $V catalogo --recursos "$N/rec"
muta; python3 - "$N/rec/en.lproj/Home.stringsdict" <<'PY'
import plistlib, sys
d = plistlib.load(open(sys.argv[1], "rb")); d.pop("home.nb.words", None); plistlib.dump(d, open(sys.argv[1], "wb"))
PY
espera "mutación 15: un plural de Inicio que falta en el inglés" 1 $V catalogo --recursos "$N/rec"

echo "(a) literales plantados en el producto (vista, núcleo, plataforma, y los archivos de F2)"
mk() { rm -rf "$N/p"; mkdir -p "$N/p/Sources/SkyWhisper" "$N/p/Sources/SkyWhisperCore" "$N/p/Sources/SkyWhisperPlatform" "$N/p/scripts/i18n"; cp scripts/i18n/fase3.txt "$N/p/scripts/i18n/fase3.txt"; }
mk; print -r -- 'import SwiftUI
struct DictionaryView: View { var body: some View { Text("Hola mundo") } }' > "$N/p/Sources/SkyWhisper/DictionaryView.swift"
espera "literal plantado en una vista (DictionaryView.swift)" 1 $V literales --raiz "$N/p"
mk; print -r -- 'enum EngineHealthX { static let m = "El motor se rompió del todo" }' > "$N/p/Sources/SkyWhisperCore/EngineHealthX.swift"
espera "literal plantado en el núcleo (EngineHealthX.swift)" 1 $V literales --raiz "$N/p"
mk; print -r -- 'public enum PermsX { public static let t = "Falta el permiso" }' > "$N/p/Sources/SkyWhisperPlatform/PermsX.swift"
espera "literal plantado en Platform (PermsX.swift)" 1 $V literales --raiz "$N/p"
mk; print -r -- 'import SwiftUI
struct X: View { var body: some View { Button("Cancelar") {} } }' > "$N/p/Sources/SkyWhisper/BotonX.swift"
espera "una palabra suelta («Cancelar») también es un hallazgo" 1 $V literales --raiz "$N/p"
mk; print -r -- 'let f = "EEEE d '"'"'de'"'"' MMMM"; let g = "yyyy-MM-dd HH:mm"' > "$N/p/Sources/SkyWhisperCore/Fechas.swift"
espera "una plantilla de fecha no es un texto" 0 $V literales --raiz "$N/p"
# P5F3b: los archivos de F2 ya no están aplazados (fase3.txt vacío): un literal plantado en cada uno SÍ es un hallazgo.
mk; print -r -- 'struct StyleView { let t = "Poner un ejemplo nuevo" }' > "$N/p/Sources/SkyWhisper/StyleView.swift"
espera "P5F3b: un literal plantado en StyleView SÍ es un hallazgo" 1 $V literales --raiz "$N/p"
mk; print -r -- 'struct LibraryDetail { let t = "Guardar la corrección ahora" }' > "$N/p/Sources/SkyWhisper/LibraryDetail.swift"
espera "P5F3b: un literal plantado en LibraryDetail (Biblioteca) SÍ es un hallazgo" 1 $V literales --raiz "$N/p"
mk; print -r -- 'struct LibraryFormat { let t = "Hoy a las nueve y media" }' > "$N/p/Sources/SkyWhisperCore/LibraryFormat.swift"
espera "P5F3b: un literal plantado en LibraryFormat SÍ es un hallazgo" 1 $V literales --raiz "$N/p"
mk; print -r -- 'final class DictationController { func f() { notify(.error("No se pudo pegar otra vez")) } }' > "$N/p/Sources/SkyWhisperCore/DictationController.swift"
espera "P5F3b: un literal plantado en un aviso del dictado SÍ es un hallazgo" 1 $V literales --raiz "$N/p"
grep -qvE '^(#|$)' scripts/i18n/fase3.txt && mal "fase3.txt no está vacío" || ok "fase3.txt vacío: ningún archivo aplazado"
mk; print -r -- 'enum StatusMenuSpec { static let t = "Salir de SkyWhisper del todo" }' > "$N/p/Sources/SkyWhisperCore/StatusMenuSpec.swift"
espera "P5F3a: un literal plantado en StatusMenuSpec (ya migrado) SÍ es un hallazgo" 1 $V literales --raiz "$N/p"
mk; print -r -- 'enum WelcomeStrings { static let t = "Bienvenida a otro sitio" }' > "$N/p/Sources/SkyWhisper/Welcome/WelcomeStrings.swift" 2>/dev/null || { mkdir -p "$N/p/Sources/SkyWhisper/Welcome"; print -r -- 'enum WelcomeStrings { static let t = "Bienvenida a otro sitio" }' > "$N/p/Sources/SkyWhisper/Welcome/WelcomeStrings.swift"; }
espera "P5F3a: un literal plantado en la bienvenida SÍ es un hallazgo" 1 $V literales --raiz "$N/p"
mk; print -r -- 'enum LogCatalog { static let t = "Otra frase de registro" }' > "$N/p/Sources/SkyWhisperCore/LogModel.swift"
espera "P5F3a: un literal plantado en LogModel (Registros) SÍ es un hallazgo" 1 $V literales --raiz "$N/p"
mk; { print -r -- '// i18n:no-archivo prueba: datos del motor'; print -r -- 'let a = "frase del motor uno"; let b = "frase del motor dos"'; } > "$N/p/Sources/SkyWhisperCore/Datos.swift"
espera "marca de archivo con motivo: pasa y cuenta UNA marca" 0 $V literales --raiz "$N/p"
print -r -- "$LAST" | grep -q ' 1 marcas' && ok "cuenta 1 marca" || mal "la cuenta de marcas no es 1"
mk; { print -r -- '// i18n:no-archivo'; print -r -- 'let a = "frase del motor uno"'; } > "$N/p/Sources/SkyWhisperCore/Datos.swift"
espera "marca de archivo SIN motivo no vale" 1 $V literales --raiz "$N/p"
mk; for i in $(seq 1 71); do print -r -- "let t$i = \"Texto interno número $i\" // i18n:no prueba"; done > "$N/p/Sources/SkyWhisperCore/Marcas.swift"
espera "71 marcas superan el tope de 70" 1 $V literales --raiz "$N/p"
print -r -- "$LAST" | grep -q 'superan el tope de 70' && ok "lo dice: «superan el tope de 70»" || mal "no dice que supera el tope"

# Lo que se refutó del instrumento: cada comprobación nueva falla con su defecto plantado y pasa sin él.
echo "(e) «registro o consola» se decide por el literal, no por la línea"
mk; print -r -- 'import SwiftUI
struct X: View { var body: some View { let _m = Text(verbatim: String(format: "Llevas %d", 3) + "dictados hoy"); print("x"); return _m } }' > "$N/p/Sources/SkyWhisper/X.swift"
espera "un texto de pantalla en la misma línea que un print(\"x\") es un hallazgo" 1 $V literales --raiz "$N/p"
mk; print -r -- 'func f() { print("Mensaje largo para la consola de quien desarrolla") }' > "$N/p/Sources/SkyWhisperCore/X.swift"
espera "(control +): el texto DENTRO de print( sigue siendo interno" 0 $V literales --raiz "$N/p"
mk; print -r -- 'func f() { Log.info("Mensaje largo de registro", "otro mensaje largo") }' > "$N/p/Sources/SkyWhisperCore/X.swift"
espera "(control +): varios literales dentro de la misma llamada de registro" 0 $V literales --raiz "$N/p"
mk; print -r -- 'func f() { print("x"); let t = "Texto largo de pantalla" }' > "$N/p/Sources/SkyWhisperCore/X.swift"
espera "el literal que viene DESPUÉS de un print( ya cerrado es un hallazgo" 1 $V literales --raiz "$N/p"
mk; print -r -- 'let a = "¿"; let b = "¡"; let c = "ñ"; let d = "?!"' > "$N/p/Sources/SkyWhisperCore/X.swift"
espera "I4: un literal de solo signos o de una sola letra no es texto de pantalla" 0 $V literales --raiz "$N/p"
mk; print -r -- 'let a = "¿Qué?"' > "$N/p/Sources/SkyWhisperCore/X.swift"
espera "I4 (control −): «¿Qué?» sí es texto" 1 $V literales --raiz "$N/p"

echo "(f) cada L(\"clave\") del código existe en las tres tablas y las armadas al ejecutar se comprueban por su prefijo"
rm -rf "$N/src"; mkdir -p "$N/src/SkyWhisper"
print -r -- 'import SwiftUI
struct V: View { var body: some View { Text(L("home.today")) } }' > "$N/src/SkyWhisper/V.swift"
espera "una clave que existe pasa" 0 python3 -I scripts/i18n/catalogo.py --fuentes "$N/src" --dinamicas "$N/vacio.txt"
print -r -- 'struct V { let t = L("home.clave.fantasma") }' > "$N/src/SkyWhisper/V.swift"
espera "B2: L(\"home.clave.fantasma\") plantada" 1 python3 -I scripts/i18n/catalogo.py --fuentes "$N/src" --dinamicas "$N/vacio.txt"
print -r -- "$LAST" | grep -q 'V.swift:1: la clave «home.clave.fantasma» no existe' && ok "nombra archivo, línea y clave" || mal "no nombra archivo, línea y clave"
print -r -- 'struct V { let t = Lcount("home.nb.fantasma", 3); let u = L10n.lookup("logs.msg.fantasma") }' > "$N/src/SkyWhisper/V.swift"
espera "B2: Lcount y L10n.lookup también se leen" 1 python3 -I scripts/i18n/catalogo.py --fuentes "$N/src" --dinamicas "$N/vacio.txt"
print -r -- "$LAST" | grep -q 'home.nb.fantasma' && print -r -- "$LAST" | grep -q 'logs.msg.fantasma' && ok "las dos claves salen" || mal "falta una de las dos claves"
print -r -- 'struct V { let t = L(ok ? "home.today" : "home.clave.otra") }' > "$N/src/SkyWhisper/V.swift"
espera "B2: la clave dentro de un ternario también se comprueba" 1 python3 -I scripts/i18n/catalogo.py --fuentes "$N/src" --dinamicas "$N/vacio.txt"
print -r -- '// L("home.clave.en.un.comentario")
/// `L("home.otra.en.un.comentario")`
struct V { let t = L("home.today") }' > "$N/src/SkyWhisper/V.swift"
espera "B2 (control +): las claves de los comentarios no cuentan" 0 python3 -I scripts/i18n/catalogo.py --fuentes "$N/src" --dinamicas "$N/vacio.txt"
print -r -- 'struct V { let t = L("logs.msg.\(evento)") }' > "$N/src/SkyWhisper/V.swift"
espera "B2: un prefijo armado al ejecutar y sin declarar falla" 1 python3 -I scripts/i18n/catalogo.py --fuentes "$N/src" --dinamicas "$N/vacio.txt"
print -r -- 'logs.msg. | las frases del registro' > "$N/din.txt"
espera "B2 (control +): con el prefijo declarado pasa" 0 python3 -I scripts/i18n/catalogo.py --fuentes "$N/src" --dinamicas "$N/din.txt"
print -r -- 'logs.msg. | las frases del registro
logs.nada. | un prefijo que no se usa' > "$N/din.txt"
espera "B2: un prefijo declarado que el código ya no usa falla" 1 python3 -I scripts/i18n/catalogo.py --fuentes "$N/src" --dinamicas "$N/din.txt"
print -r -- 'struct V { let t = L("zzz.nada.\(x)") }' > "$N/src/SkyWhisper/V.swift"; print -r -- 'zzz.nada. | prefijo sin claves' > "$N/din.txt"
espera "B2: un prefijo declarado sin ninguna clave en las tablas falla" 1 python3 -I scripts/i18n/catalogo.py --fuentes "$N/src" --dinamicas "$N/din.txt"

echo "(g) plurales con «one» ≠ «other» en cada idioma"
pl() { rm -rf "$N/rec"; cp -R "$R" "$N/rec"; python3 -I - "$N/rec/$1.lproj/$2.stringsdict" "$3" "$4" "$5" <<'PY'
import plistlib, sys
ruta, clave, forma, texto = sys.argv[1:5]
d = plistlib.load(open(ruta, "rb")); d[clave]["count"][forma] = texto; plistlib.dump(d, open(ruta, "wb"))
PY
}
pl it Home home.dictations one '%lld dettature'
espera "en italiano «one» con la forma del plural" 1 $V catalogo --recursos "$N/rec"
pl it Home home.dictations other '%lld dettatura'
espera "en italiano «other» con la forma del singular" 1 $V catalogo --recursos "$N/rec"
print -r -- "$LAST" | grep -q 'home.dictations: en it «one» y «other» son iguales' && ok "Lo dicen: «one» y «other» son iguales" || mal "no dice que son iguales"
pl it Settings settings.limit.seconds one '%lld secondi'
espera "settings.limit.seconds en italiano con «one» = «%lld secondi»" 1 $V catalogo --recursos "$N/rec"
pl en Home home.dictations one '%lld dictations'
espera "C: en inglés «one» = «other»" 1 $V catalogo --recursos "$N/rec"
pl es Library library.dictations one '%lld dictados'
espera "C: en español «one» = «other»" 1 $V catalogo --recursos "$N/rec"
rm -rf "$N/rec"; cp -R "$R" "$N/rec"; grep -v '^plural:' scripts/i18n/permitidos.txt > "$N/perm.txt"
espera "los dos plurales invariables sin su línea «plural:» en permitidos.txt fallan" 1 python3 -I scripts/i18n/catalogo.py --permitidos "$N/perm.txt"
espera "(control +) con su línea «plural:» pasan" 0 $V catalogo

echo "(h) la matriz no depende de la hora del día"
mkdir -p "$N/cap"; sed -E 's/createdAt: fixed,/createdAt: now.addingTimeInterval(-30),/' Sources/SkyWhisper/Capturas.swift > "$N/cap/Capturas.swift"
espera "un seedExtra que vuelve a usar «ahora − 30 s» falla la guardia" 1 zsh scripts/i18n/pantallas.sh guardia-hora "$N/cap/Capturas.swift"
espera "(control +) el Capturas.swift de verdad pasa la guardia" 0 zsh scripts/i18n/pantallas.sh guardia-hora

echo "(i) el lector de pseudo sigue cazando lo sin traducir, pero tolera una hora mal leída y un texto cortado con «…»"
mkdir -p "$N/ps"; print -r -- "home.today" > "$N/ps/claves.txt"; print -r -- "Mándale a Marta el presupuesto de la clínica y dile que lo reviso mañana." > "$N/ps/datos.txt"
pseudo() { print -r -- "$1" > "$N/ps/ocr.txt"; python3 -I scripts/i18n/pantallas.py pseudo --ocr "$N/ps/ocr.txt" --claves "$N/ps/claves.txt" --datos "$N/ps/datos.txt" --texto-ok "$N/ps/datos.txt"; }
espera "pseudo: una frase en español sin corchetes es un hallazgo" 1 pseudo "0.1 0.1 0.5 0.2	Revisa la propuesta antes del viernes"
espera "pseudo (control +): la misma línea entre corchetes pasa" 0 pseudo "0.1 0.1 0.5 0.2	[Revisa la propuesta antes del viernes···]"
espera "pseudo (control +): una hora con el sufijo mal leído («12:52DM») pasa" 0 pseudo "0.1 0.1 0.5 0.2	AS 12:52DM"
espera "pseudo (control +): un dato cortado con «…» («maña…») pasa" 0 pseudo "0.1 0.1 0.5 0.2	la clínica y dile que lo reviso maña..."
espera "pseudo: una palabra suelta de verdad con «…» al final sigue siendo un hallazgo" 1 pseudo "0.1 0.1 0.5 0.2	la propuesta quedó pendiente..."
print -r -- "Pulsa la tecla..." > "$N/ps/frases.txt"
corte() { print -r -- "$1" > "$N/ps/ocr.txt"; python3 -I scripts/i18n/pantallas.py corte --ocr "$N/ps/ocr.txt" --frases "$N/ps/frases.txt" --idioma es; }
espera "corte (control +): «tecia» por «tecla» (el OCR sobre fondo oscuro) no es una frase cortada" 0 corte "0.1 0.1 0.5 0.2	Pulsa la tecia..."
espera "corte: «Pulsa la» a secas SÍ es una frase cortada" 1 corte "0.1 0.1 0.5 0.2	Pulsa la"

if [ -n "$APP" ]; then
  echo "(b) .app"
  ditto "$APP" "$N/sin.app"; rm -rf "$N/sin.app/Contents/Resources/SkyWhisper_SkyWhisperCore.bundle"
  espera "el .app sin su paquete de recursos" 1 $V app "$N/sin.app"
  print -r -- "$LAST" | grep -q 'no lleva SkyWhisper_SkyWhisperCore.bundle' && ok "lo dice: «no lleva SkyWhisper_SkyWhisperCore.bundle»" || mal "no dice por qué falla"
  ditto "$APP" "$N/sin2.app"; rm -rf "$N/sin2.app/Contents/Resources/it.lproj"
  espera "el .app sin InfoPlist.strings del italiano" 1 $V app "$N/sin2.app"
fi

if [ -n "$PRUEBAS" ]; then
  echo "(a) pruebas sin el italiano"
  rsync -a --exclude .git --exclude .tmp --exclude .build --exclude bench --exclude spikes --exclude docs --exclude design --exclude publico ./ "$N/copia/"
  rm -rf "$N/copia/Sources/SkyWhisperCore/Resources/it.lproj"
  ( cd "$N/copia" && swift test --filter I18n > "$N/pruebas.log" 2>&1 ) && rc=0 || rc=$?
  [ "$rc" != 0 ] && ok "swift test --filter I18n falla sin it.lproj ($(grep -c 'error:' "$N/pruebas.log") errores)" || mal "las pruebas pasan aunque falte el italiano"
fi
rm -rf "$N"
(( malos == 0 )) && { echo "controles negativos: todos se comportan como se esperaba"; exit 0; } || { echo "controles negativos: $malos fallan"; exit 1; }
