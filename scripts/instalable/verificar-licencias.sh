#!/bin/zsh
# verificar-licencias.sh <SkyWhisper.app> [<raíz del DMG montado>]   ·   verificar-licencias.sh --autoprueba
# Lo que los avisos de antes no podían ver (solo contaban filas de una tabla):
#  1. cada *.dist-info del Python embebido del .app trae un texto de licencia no vacío (licenses/, LICENSE*, COPYING*, NOTICE*), y
#     cada carpeta de paquete tiene su *.dist-info; se imprimen los que no (0 es lo exigido);
#  2. THIRD-PARTY-NOTICES.md nombra OpenSSL y expat y cada texto que enlaza existe en el .app;
#  3. cada enlace relativo de THIRD-PARTY-NOTICES.md funciona desde donde se lee: el .app (Contents/Resources/) y, si se da, la raíz del DMG;
#  4. LICENSE.txt (la licencia MIT a nombre de su titular y el aviso de que el nombre «SkyWhisper» y su icono no entran en ella, en los tres idiomas) está en el .app y, si se da, en la raíz del DMG.
# Salida 0 solo si todo está bien. --autoprueba arma un árbol mínimo, ve que pasa, y le quita una licencia y le rompe un enlace: tiene que fallar las dos.
setopt null_glob
contar_sin_licencia() {   # <site-packages>  → imprime "dist-info sin texto" una por línea
  local d di n hay   # declaradas aquí: en zsh, `local` dentro de un bucle repite y IMPRIME el valor
  for d in "$1"/*.dist-info; do
    [ -n "$(find "$d" -type f -size +0 \( -ipath '*/licenses/*' -o -iname 'LICEN[CS]E*' -o -iname 'COPYING*' -o -iname 'NOTICE*' \) -print -quit 2>/dev/null)" ] || echo "${d:t}"
  done
  for d in "$1"/*(/); do   # carpetas de paquete sin dist-info (nada que decir de __pycache__ ni de datos sueltos)
    [[ "${d:t}" == (__pycache__|bin|*.dist-info|*.libs) ]] && continue
    [ -f "$d/__init__.py" ] || continue
    n="${d:t}"; hay=0
    for di in "$1"/*.dist-info; do
      [ -f "$di/top_level.txt" ] && grep -qxF "$n" "$di/top_level.txt" && hay=1 && break
      [ -f "$di/RECORD" ] && grep -q "^$n/__init__.py," "$di/RECORD" && hay=1 && break
    done
    [ $hay = 1 ] || echo "paquete sin dist-info: $n"
  done
}
enlaces_rotos() {   # <archivo md>  → imprime los enlaces relativos que no existen desde la carpeta del archivo
  local base="${1:h}" e
  grep -o '](\([^)]*\))' "$1" | sed -e 's/^](//' -e 's/)$//' | grep -v -E '^(https?:|#)' | sort -u | while IFS= read -r e; do
    [ -f "$base/$e" ] || echo "$e"
  done
}
aviso_mal() {   # <LICENSE.txt>  → imprime qué le falta (nada si está completo)
  local f="$1" frase
  [ -s "$f" ] || { echo "no existe o está vacío"; return; }
  [ "$(head -1 "$f")" = "MIT License" ] || echo "no empieza por «MIT License»"
  grep -Eq 'Copyright \(c\) 2026 [[:upper:]][[:alpha:]]+ [[:upper:]]' "$f" || echo "no lleva «Copyright (c) 2026» con su titular"
  for frase in 'not covered by the MIT license' 'no están cubiertos por la licencia MIT' 'non sono coperti dalla licenza MIT'; do grep -q "$frase" "$f" || echo "no lleva la frase de marca «$frase»"; done
}
revisar() {   # <app> [<raiz dmg>]
  local APP="$1" DMGR="${2:-}" R="$1/Contents/Resources" SP MAL=0 x n
  SP="$(echo "$R"/Engine/python/lib/python3.12/site-packages)"; [ -d "$SP" ] || { echo "FALLA: no hay $SP"; return 1; }
  n="$(ls -d "$SP"/*.dist-info | wc -l | tr -d ' ')"; x="$(contar_sin_licencia "$SP")"
  if [ -z "$x" ]; then echo "OK    $n paquetes (*.dist-info) en el .app, 0 sin texto de licencia"; else echo "FALLA $(echo "$x" | wc -l | tr -d ' ') sin texto de licencia (de $n):"; echo "$x" | sed 's/^/        /'; MAL=1; fi
  local N="$R/THIRD-PARTY-NOTICES.md"
  [ -s "$N" ] || { echo "FALLA: falta $N"; return 1; }
  for x in OpenSSL Expat; do grep -qi "| $x |" "$N" && echo "OK    THIRD-PARTY-NOTICES.md nombra $x con su licencia" || { echo "FALLA THIRD-PARTY-NOTICES.md no nombra $x"; MAL=1; }; done
  x="$(enlaces_rotos "$N")"; if [ -z "$x" ]; then echo "OK    enlaces de THIRD-PARTY-NOTICES.md desde el .app: $(grep -o '](\([^)]*\))' "$N" | grep -v -c -E '^\]\((https?:|#)') relativos, 0 rotos"; else echo "FALLA enlaces rotos desde el .app:"; echo "$x" | sed 's/^/        /'; MAL=1; fi
  x="$(aviso_mal "$R/LICENSE.txt")"; if [ -z "$x" ]; then echo "OK    LICENSE.txt del .app: MIT a nombre de su titular y aviso de marca en los 3 idiomas"; else echo "FALLA LICENSE.txt del .app:"; echo "$x" | sed 's/^/        /'; MAL=1; fi
  if [ -n "$DMGR" ]; then
    x="$(aviso_mal "$DMGR/LICENSE.txt")"; if [ -z "$x" ]; then echo "OK    LICENSE.txt de la raíz del DMG: MIT a nombre de su titular y aviso de marca en los 3 idiomas"; else echo "FALLA LICENSE.txt de la raíz del DMG:"; echo "$x" | sed 's/^/        /'; MAL=1; fi
    [ -s "$DMGR/THIRD-PARTY-NOTICES.md" ] || { echo "FALLA: la raíz del DMG no tiene THIRD-PARTY-NOTICES.md"; return 1; }
    x="$(enlaces_rotos "$DMGR/THIRD-PARTY-NOTICES.md")"; if [ -z "$x" ]; then echo "OK    enlaces de THIRD-PARTY-NOTICES.md desde la raíz del DMG: 0 rotos"; else echo "FALLA enlaces rotos desde la raíz del DMG:"; echo "$x" | sed 's/^/        /'; MAL=1; fi
  fi
  return $MAL
}
if [ "${1:-}" = "--autoprueba" ]; then
  T="$(mktemp -d)"; trap 'rm -rf "$T"' EXIT; A="$T/X.app"; R="$A/Contents/Resources"; SP="$R/Engine/python/lib/python3.12/site-packages"
  mkdir -p "$SP/uno-1.0.dist-info/licenses" "$SP/uno" "$R/Licencias" "$T/raiz"; echo MIT > "$SP/uno-1.0.dist-info/licenses/LICENSE"; : > "$SP/uno/__init__.py"; echo uno > "$SP/uno-1.0.dist-info/top_level.txt"
  printf 'MIT License\n\nCopyright (c) 2026 Ana Ejemplo\n\nnot covered by the MIT license\nno están cubiertos por la licencia MIT\nnon sono coperti dalla licenza MIT\n' > "$R/LICENSE.txt"
  echo texto > "$R/Licencias/a.txt"; printf '| OpenSSL | 3 | Apache-2.0 | [x](Licencias/a.txt) |\n| Expat | 2 | MIT | [x](Licencias/a.txt) |\n' > "$R/THIRD-PARTY-NOTICES.md"
  printf '| OpenSSL | 3 | Apache-2.0 | [x](X.app/Contents/Resources/Licencias/a.txt) |\n| Expat | 2 | MIT | [y](X.app/Contents/Resources/Licencias/a.txt) |\n' > "$T/raiz/THIRD-PARTY-NOTICES.md"; mkdir -p "$T/raiz/X.app"; cp -R "$R" "$T/raiz/X.app/Contents-copia" 2>/dev/null; mkdir -p "$T/raiz/X.app/Contents"; rm -rf "$T/raiz/X.app/Contents-copia"; cp -R "$R" "$T/raiz/X.app/Contents/Resources"; cp "$R/LICENSE.txt" "$T/raiz/LICENSE.txt"
  revisar "$A" "$T/raiz" >/dev/null 2>&1 && echo "OK    autoprueba, control +: un árbol correcto pasa" || { echo "FALLA autoprueba: el árbol correcto no pasa"; exit 1; }
  rm "$SP/uno-1.0.dist-info/licenses/LICENSE"; revisar "$A" >/dev/null 2>&1 && { echo "FALLA autoprueba: no vio la licencia quitada"; exit 1; } || echo "OK    autoprueba, control −: una licencia quitada se encuentra"
  echo MIT > "$SP/uno-1.0.dist-info/licenses/LICENSE"
  grep -v 'non sono coperti' "$T/raiz/LICENSE.txt" > "$T/lic.txt"; cp "$T/raiz/LICENSE.txt" "$T/lic-ok.txt"; cp "$T/lic.txt" "$T/raiz/LICENSE.txt"
  revisar "$A" "$T/raiz" >/dev/null 2>&1 && { echo "FALLA autoprueba: no vio la frase de marca quitada de la raíz del DMG"; exit 1; } || echo "OK    autoprueba, control −: un LICENSE.txt sin la frase de marca en italiano se encuentra"
  cp "$T/lic-ok.txt" "$T/raiz/LICENSE.txt"; mv "$R/LICENSE.txt" "$T/guardada.txt"
  revisar "$A" "$T/raiz" >/dev/null 2>&1 && { echo "FALLA autoprueba: no vio el LICENSE.txt que falta en el .app"; exit 1; } || echo "OK    autoprueba, control −: un .app sin LICENSE.txt se encuentra"
  mv "$T/guardada.txt" "$R/LICENSE.txt"
  echo '[roto](Fonts/no-existe.txt)' >> "$T/raiz/THIRD-PARTY-NOTICES.md"
  revisar "$A" "$T/raiz" >/dev/null 2>&1 && { echo "FALLA autoprueba: no vio el enlace roto"; exit 1; } || echo "OK    autoprueba, control −: un enlace roto se encuentra"
  exit 0
fi
[ -d "${1:-}" ] || { echo "uso: verificar-licencias.sh <SkyWhisper.app> [<raíz del DMG>] | --autoprueba" >&2; exit 2; }
revisar "$@"
