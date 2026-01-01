#!/bin/zsh
# Crea el certificado autofirmado «SkyWhisper Dev Signing» en un llavero PROPIO del proyecto (nunca el del usuario).
# Adaptado de spikes/firma-estable/prueba-firma.sh, con contraseña aleatoria en un archivo de modo 600.
# Todo vive FUERA de git: ~/Library/Application Support/SkyWhisper-dev/firma/ (modo 700; archivos 600).
# `security list-keychains -d user` queda idéntico antes y después (se guarda y se compara).
# Uso: crear-certificado.sh [--forzar]
set -e
RAIZ="$(cd "$(dirname "$0")/../.." && pwd)"
source "$RAIZ/scripts/lib/comun.sh"
F="$DEV_DIR/firma"; KC="$F/skywhisper-dev.keychain-db"; P12="$F/skywhisper-dev.p12"; PWF="$F/clave.txt"
CN="SkyWhisper Dev Signing"
mkdir -p "$F"; chmod 700 "$DEV_DIR" "$F"
if [ -f "$KC" ] && [ "$1" != "--forzar" ]; then echo "ya existe el llavero del proyecto: $KC"; exit 0; fi

security list-keychains -d user > "$TMP/llaveros-antes.txt"
rm -f "$KC" "$P12" "$PWF"
umask 077
openssl rand -hex 16 > "$PWF"; chmod 600 "$PWF"; PW="$(cat "$PWF")"
W="$(mktemp -d "$TMP/cert.XXXXXX")"; trap 'rm -rf "$W"' EXIT
cat > "$W/cert.cnf" <<'C'
[req]
distinguished_name=dn
x509_extensions=ext
prompt=no
[dn]
CN=SkyWhisper Dev Signing
[ext]
basicConstraints=critical,CA:false
keyUsage=critical,digitalSignature
extendedKeyUsage=critical,codeSigning
C
openssl req -x509 -newkey rsa:2048 -nodes -keyout "$W/key.pem" -out "$W/cert.pem" -days 3650 -config "$W/cert.cnf" 2>/dev/null
openssl pkcs12 -export -inkey "$W/key.pem" -in "$W/cert.pem" -out "$P12" -name "$CN" -passout "pass:$PW"   # LibreSSL: sin -legacy
chmod 600 "$P12"
security create-keychain -p "$PW" "$KC"
security set-keychain-settings "$KC"            # sin cierre automático
security unlock-keychain -p "$PW" "$KC"
security import "$P12" -k "$KC" -P "$PW" -T /usr/bin/codesign >/dev/null
security set-key-partition-list -S apple-tool:,apple:,codesign: -s -k "$PW" "$KC" >/dev/null
chmod 600 "$KC"

security list-keychains -d user > "$TMP/llaveros-despues.txt"
if diff -q "$TMP/llaveros-antes.txt" "$TMP/llaveros-despues.txt" >/dev/null; then
  echo "OK: security list-keychains -d user idéntico antes y después"
else
  echo "FALLA: la lista de llaveros del usuario cambió"; diff "$TMP/llaveros-antes.txt" "$TMP/llaveros-despues.txt"; exit 5
fi
echo "certificado creado: $CN en $KC"
