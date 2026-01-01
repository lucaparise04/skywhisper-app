#!/bin/zsh
# notarizar.sh <dmg|app> --identidad "Developer ID Application: …" [--perfil <perfil de notarytool>] [--simular]
# Para el día que haya cuenta de Apple. Se NIEGA con cualquier identidad que no sea «Developer ID Application». --simular imprime los
# comandos exactos de notarytool y stapler SIN ejecutarlos. Sin --simular solo corre si SW_NOTARIZAR_DE_VERDAD=1 (nunca en las pruebas).
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
OBJ="$1"; shift; ID=""; PERFIL="skywhisper-notarizacion"; SIM=0
while [ $# -gt 0 ]; do case "$1" in --identidad) ID="$2"; shift ;; --perfil) PERFIL="$2"; shift ;; --simular) SIM=1 ;; *) echo "opción desconocida: $1"; exit 2 ;; esac; shift; done
[ -n "$OBJ" ] || { echo "uso: notarizar.sh <dmg|app> --identidad \"Developer ID Application: …\" [--simular]"; exit 2; }
if [[ "$ID" != "Developer ID Application: "* ]]; then echo "NO: «$ID» no es una identidad «Developer ID Application». Sin cuenta de Apple no se notariza."; exit 3; fi
CMD1=(xcrun notarytool submit "$OBJ" --keychain-profile "$PERFIL" --wait); CMD2=(xcrun stapler staple "$OBJ")
if [ "$SIM" = 1 ]; then echo "(simulado, no se ejecuta)"; echo "1) ${(q)CMD1[@]}"; echo "2) ${(q)CMD2[@]}"; exit 0; fi
[ "$SW_NOTARIZAR_DE_VERDAD" = 1 ] || { echo "NO: falta SW_NOTARIZAR_DE_VERDAD=1 (solo el día en que el dueño lo decida)"; exit 4; }
"${CMD1[@]}" && "${CMD2[@]}"
