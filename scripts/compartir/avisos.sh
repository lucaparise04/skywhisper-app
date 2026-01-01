#!/bin/bash
# Genera THIRD-PARTY-NOTICES.md: cada paquete de Engine/requirements.lock, Python, los modelos y la tipografía, con versión,
# licencia y enlace o texto. FALLA (sale 1 y lista lo que falta) si algún paquete del lock no tiene su fila en licencias.tsv,
# si una fila no coincide en versión, si una licencia está vacía o es «desconocida», si sobra una fila que el lock no tiene,
# o si falta un python, dos modelos o una tipografía, o si una fila no tiene su texto de licencia o un enlace. Sin fechas ni nada que cambie entre corridas: misma entrada, mismo archivo.
# Los textos que viajan con el código (tipografía, bibliotecas del Python embebido) se enlazan con una ruta relativa que tiene que FUNCIONAR donde se lee:
#   --enlaces repo (por omisión): rutas del repositorio · --enlaces app: como quedan dentro de Contents/Resources (Fonts/, Licencias/)
#   --prefijo P: se antepone a esas rutas (el DMG lleva el archivo en su raíz: --enlaces app --prefijo SkyWhisper.app/Contents/Resources/)
# Uso: avisos.sh [--lock Engine/requirements.lock] [--licencias scripts/compartir/licencias.tsv] [--salida THIRD-PARTY-NOTICES.md] [--enlaces repo|app] [--prefijo P]
set -euo pipefail
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
LOCK="$RAIZ/Engine/requirements.lock"; LIC="$RAIZ/scripts/compartir/licencias.tsv"; SALIDA="$RAIZ/THIRD-PARTY-NOTICES.md"; ENLACES=repo; PREFIJO=""
while [ $# -gt 0 ]; do case "$1" in
  --lock) LOCK="$2"; shift ;; --licencias) LIC="$2"; shift ;; --salida) SALIDA="$2"; shift ;; --enlaces) ENLACES="$2"; shift ;; --prefijo) PREFIJO="$2"; shift ;;
  *) echo "opción desconocida: $1" >&2; exit 2 ;; esac; shift; done
[ -f "$LOCK" ] || { echo "no existe el lock: $LOCK" >&2; exit 2; }
case "$ENLACES" in repo|app) ;; *) echo "--enlaces: repo o app" >&2; exit 2 ;; esac
[ -f "$LIC" ] || { echo "no existe licencias.tsv: $LIC" >&2; exit 2; }
BASE="$(cd "$(dirname "$LOCK")/.." && pwd)"     # raíz del código: donde se buscan los textos de licencia que son rutas

norm() { echo "$1" | tr 'A-Z_.' 'a-z--'; }
ERRORES="$(mktemp)"; trap 'rm -f "$ERRORES" "$ERRORES.lock" "$ERRORES.fil"' EXIT

# Paquetes del lock: «nombre==versión» al principio de línea (las líneas de hash y «# via» no empiezan así).
grep -E '^[A-Za-z0-9][A-Za-z0-9._-]*==' "$LOCK" | sed -E 's/[[:space:]]*\\$//' | while IFS= read -r l; do
  echo "$(norm "${l%%==*}")	${l#*==}"
done | LC_ALL=C sort -u > "$ERRORES.lock"
NLOCK="$(wc -l < "$ERRORES.lock" | tr -d ' ')"
[ "$NLOCK" -gt 0 ] || { echo "el lock no trae ningún paquete: $LOCK" >&2; exit 2; }

# Filas de licencias (sin comentarios ni líneas vacías), con el nombre normalizado.
grep -vE '^[[:space:]]*(#|$)' "$LIC" | awk -F'\t' 'BEGIN{OFS="\t"} {for(i=1;i<=6;i++) if($i=="") $i="-"; n=tolower($2); gsub(/[_.]/,"-",n); print $1, n, $3, $4, $5, $6, $2}' \
  | LC_ALL=C sort -t "$(printf '\t')" -k1,1 -k2,2 > "$ERRORES.fil"

mal() { echo "  - $*" >> "$ERRORES"; }
CONOCIDA() { case "$(echo "$1" | tr 'A-Z' 'a-z')" in ""|desconocida|unknown|"sin licencia"|"-"|"—"|"n/a"|"none") return 1 ;; *) return 0 ;; esac; }

# 1. Cada paquete del lock, con su fila, su versión, su licencia y su enlace.
while IFS="$(printf '\t')" read -r nombre version; do
  fila="$(awk -F'\t' -v n="$nombre" '$1=="paquete" && $2==n' "$ERRORES.fil")"
  if [ -z "$fila" ]; then mal "paquete sin fila en licencias.tsv: $nombre==$version"; continue; fi
  [ "$(echo "$fila" | wc -l | tr -d ' ')" = 1 ] || mal "paquete repetido en licencias.tsv: $nombre"
  v="$(echo "$fila" | head -1 | cut -f3)"; lic="$(echo "$fila" | head -1 | cut -f4)"; enl="$(echo "$fila" | head -1 | cut -f5)"
  [ "$v" = "$version" ] || mal "versión distinta para $nombre: lock=$version, licencias.tsv=$v"
  CONOCIDA "$lic" || mal "licencia desconocida o vacía: $nombre==$version"
  { [ -n "$enl" ] && [ "$enl" != "-" ]; } || mal "sin enlace ni texto: $nombre==$version"
done < "$ERRORES.lock"

# 2. Filas de paquetes que el lock ya no tiene.
awk -F'\t' '$1=="paquete" {print $2}' "$ERRORES.fil" | while IFS= read -r n; do
  grep -q "^$n	" "$ERRORES.lock" || mal "fila de un paquete que no está en el lock: $n"
done

# 3. Python, modelos y tipografía; sin licencia conocida no entra. Los enlaces que son rutas tienen que existir.
cuenta() { awk -F'\t' -v t="$1" '$1==t' "$ERRORES.fil" | wc -l | tr -d ' '; }
[ "$(cuenta python)" -ge 1 ] || mal "falta la fila de Python"
[ "$(cuenta modelo)" -ge 2 ] || mal "faltan modelos: hay $(cuenta modelo), hacen falta 2 (voz y limpieza)"
[ "$(cuenta tipografia)" -ge 1 ] || mal "falta la fila de la tipografía"
[ "$(cuenta biblioteca)" -ge 1 ] || mal "faltan las bibliotecas que lleva dentro el Python embebido (OpenSSL, expat…)"
for b in openssl expat; do awk -F'\t' -v b="$b" '$1=="biblioteca" && tolower($7) ~ b' "$ERRORES.fil" | grep -q . || mal "falta la fila de la biblioteca $b del Python embebido"; done
while IFS="$(printf '\t')" read -r tipo n v lic enl nota orig; do
  [ "$tipo" = paquete ] && continue
  case "$tipo" in python|modelo|tipografia|biblioteca) ;; *) mal "tipo desconocido «$tipo» en la fila $orig"; continue ;; esac
  CONOCIDA "$lic" || mal "licencia desconocida o vacía: $orig"
  case "$enl" in http://*|https://*) ;; ""|"-") mal "sin enlace ni texto: $orig" ;; *) [ -f "$BASE/$enl" ] || mal "el texto de licencia $enl no existe (fila $orig)" ;; esac
done < "$ERRORES.fil"

if [ -s "$ERRORES" ]; then
  echo "AVISOS: no se genera $(basename "$SALIDA"); falta o está mal:" >&2; sort "$ERRORES" >&2; exit 1
fi

# 4. El documento.
# Ruta de un texto local tal como se lee en el sitio donde va el archivo (ver --enlaces).
ruta() { local r="$1"; if [ "$ENLACES" = app ]; then case "$r" in assets/fonts/*) r="Fonts/${r#assets/fonts/}" ;; scripts/instalable/licencias/*) r="Licencias/${r#scripts/instalable/licencias/}" ;; esac; r="$PREFIJO$r"; fi; echo "$r"; }
fila_md() { awk -F'\t' -v t="$1" '$1==t {print $7 "\t" $3 "\t" $4 "\t" $5}' "$ERRORES.fil" | while IFS="$(printf '\t')" read -r n v l e; do
    case "$e" in http://*|https://*) e="<$e>" ;; *) e="[$(ruta "$e")]($(ruta "$e"))" ;; esac; printf '| %s | %s | %s | %s |\n' "$n" "$v" "$l" "$e"; done; }
{
  echo "# Third-party notices"
  echo
  echo "SkyWhisper is built on the open-source software, models and typeface listed below. Each one keeps its own license; the name,"
  echo "version, license and a link to the license text (or the text itself, where noted) are given for every item. This file is generated"
  echo "by \`scripts/compartir/avisos.sh\` from \`Engine/requirements.lock\` and \`scripts/compartir/licencias.tsv\`: do not edit it by hand."
  echo
  echo "SkyWhisper itself has no third-party Swift dependencies: it uses only the frameworks that ship with macOS and the Swift toolchain."
  echo
  echo "## Python runtime"
  echo
  echo "| Name | Version | License | Text |"; echo "|---|---|---|---|"; fila_md python
  echo
  echo "## Models (downloaded when the app is installed, not stored in this repository)"
  echo
  echo "| Name | Revision | License | Text |"; echo "|---|---|---|---|"; fila_md modelo
  echo
  awk -F'\t' '$1=="modelo" && $6!="" {printf "- **%s**: %s\n", $7, $6}' "$ERRORES.fil"
  echo
  echo "## Typeface (included in this repository)"
  echo
  echo "| Name | Version | License | Text |"; echo "|---|---|---|---|"; fila_md tipografia
  echo
  echo "## Libraries inside the embedded Python (compiled into \`libpython3.12.dylib\`)"
  echo
  echo "The Python runtime above is a self-contained build that carries these C libraries inside its own binary; each one keeps its license."
  echo "The text of each license is included with the app (see the links). The standard libraries of macOS that Python also uses (zlib, libedit, ncurses)"
  echo "are not shipped: they belong to the system."
  echo
  echo "| Name | Version | License | Text |"; echo "|---|---|---|---|"; fila_md biblioteca
  echo
  awk -F'\t' '$1=="biblioteca" && $6!="" {printf "- **%s**: %s\n", $7, $6}' "$ERRORES.fil"
  echo
  echo "## Python packages ($NLOCK, pinned with hashes in \`Engine/requirements.lock\`)"
  echo
  echo "| Package | Version | License | Page |"; echo "|---|---|---|---|"; fila_md paquete
  echo
  echo "Where a package declares a compound expression (for example \`Apache-2.0 AND CNRI-Python\`), the SPDX operators are PyPI's own."
  echo "The license text of every package is inside the app, in its own \`*.dist-info/licenses/\` folder. For the few packages whose wheel ships none"
  echo "(kernels, mlx-whisper, sentencepiece, tokenizers) SkyWhisper adds the standard text of the license the package declares, in that same place."
} > "$SALIDA"
echo "avisos: $NLOCK paquetes + $(cuenta python) python + $(cuenta modelo) modelos + $(cuenta tipografia) tipografía + $(cuenta biblioteca) bibliotecas del Python → $SALIDA"
