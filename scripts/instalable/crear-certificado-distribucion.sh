#!/bin/zsh
# Crea el certificado «SkyWhisper Distribution» (20 años, ) en un llavero PROPIO, separado del de desarrollo.
# Vive FUERA de git: ~/Library/Application Support/SkyWhisper-dev/firma/distribucion/ (carpeta 700, archivos 600).
# Usa /usr/bin/openssl (LibreSSL): el de Homebrew exporta .p12 que `security import` rechaza. La clave nunca se imprime.
# Invariante: `security list-keychains -d user` idéntico antes y después. Uso: crear-certificado-distribucion.sh [--forzar]
# NUNCA destruye una clave que ya existe (S1 M-4): si en el destino hay un .p12, un clave.txt o un llavero y no están el llavero y el .p12
# juntos (el caso normal, que solo avisa y sale 0), SE NIEGA y sale 3 sin tocar nada. La única forma de borrar y regenerar es --forzar, que
# deja a todos los que instalaron SkyWhisper con una firma distinta (vuelven a dar los 3 permisos): ver docs/instalable/CLAVE-DE-FIRMA.md.
# Reconstruir el llavero a partir del .p12 que ya existe, sin regenerarlo, también está en ese documento.
set -e
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"; source "$RAIZ/scripts/instalable/lib.sh"
F="$DIST_DIR"; KC="$F/skywhisper-distribucion.keychain-db"; ARCHP="$F/skywhisper-distribucion.p12"; PWF="$F/clave.txt"
if [ -f "$KC" ] && [ -f "$ARCHP" ] && [ "$1" != "--forzar" ]; then echo "ya existe el llavero de distribución: $KC"; exit 0; fi
if [ "$1" != "--forzar" ] && { [ -e "$KC" ] || [ -e "$ARCHP" ] || [ -e "$PWF" ]; }; then
  echo "SE NIEGA: en $F ya hay material de la clave de firma ($([ -e "$ARCHP" ] && echo ".p12 ")$([ -e "$PWF" ] && echo "clave.txt ")$([ -e "$KC" ] && echo "llavero")) y no están completos el llavero y el .p12." >&2
  echo "Crear otro certificado dejaría a quien ya instaló SkyWhisper con una firma distinta (volvería a dar los 3 permisos) y borraría esa clave." >&2
  echo "Para reconstruir el llavero a partir del .p12 que existe, sin regenerar nada: docs/instalable/CLAVE-DE-FIRMA.md. Solo si de verdad quieres borrarlo todo y regenerar: --forzar." >&2
  exit 3
fi
mkdir -p "$F"; chmod 700 "$(dirname "$F")" "$F" 2>/dev/null || true
security list-keychains -d user > "$SW_TMP/llaveros-dist-antes.txt"
rm -f "$KC" "$ARCHP" "$PWF"; umask 077
/usr/bin/openssl rand -hex 16 > "$PWF"; chmod 600 "$PWF"; PW="$(cat "$PWF")"
W="$(mktemp -d "$SW_TMP/cert.XXXXXX")"; trap 'rm -rf "$W"' EXIT
cat > "$W/cert.cnf" <<C
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=$CERT_DIST_CN
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
C
/usr/bin/openssl req -x509 -newkey rsa:2048 -nodes -keyout "$W/key.pem" -out "$W/cert.pem" -days 7300 -config "$W/cert.cnf" 2>/dev/null
/usr/bin/openssl pkcs12 -export -inkey "$W/key.pem" -in "$W/cert.pem" -out "$ARCHP" -name "$CERT_DIST_CN" -passout "pass:$PW"
chmod 600 "$ARCHP"
security create-keychain -p "$PW" "$KC"; security set-keychain-settings "$KC"; security unlock-keychain -p "$PW" "$KC"
security import "$ARCHP" -k "$KC" -P "$PW" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" "$KC" >/dev/null
chmod 600 "$KC"
security list-keychains -d user > "$SW_TMP/llaveros-dist-despues.txt"
if diff -q "$SW_TMP/llaveros-dist-antes.txt" "$SW_TMP/llaveros-dist-despues.txt" >/dev/null; then echo "OK: security list-keychains -d user idéntico antes y después"
else echo "FALLA: la lista de llaveros del usuario cambió"; diff "$SW_TMP/llaveros-dist-antes.txt" "$SW_TMP/llaveros-dist-despues.txt"; exit 5; fi
echo "certificado creado: $CERT_DIST_CN (20 años) en $KC"
