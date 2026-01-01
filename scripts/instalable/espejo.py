#!/usr/bin/env python3
"""Espejo local de modelos para las pruebas de la descarga (nunca sale a internet; solo escucha en 127.0.0.1).

Sirve  /<dueño>/<repo>/resolve/<revisión>/<ruta>  con Range, ETag y, si se pide, límite de velocidad y cortes a propósito.

  espejo.py --mapa <dueño>/<repo>=<carpeta> [--mapa …] [--puerto 0] [--limite-mbs 200]
            [--cortar-en BYTES] [--corromper DESPLAZAMIENTO] [--registro ARCHIVO] [--puerto-archivo ARCHIVO]

  --puerto 0        pide un puerto libre al sistema (nunca uno fijo: puede ser de otra sesión); imprime «PUERTO <n>».
  --limite-mbs N    tope de velocidad por respuesta, en MB/s (el plano usa 200).
  --limite-repo R=N tope propio de un repositorio (para que la limpieza tarde lo bastante como para dictar mientras baja).
  --cortar-en N     la primera respuesta de cada archivo se corta tras N bytes (cierra la conexión): prueba la reanudación.
  --corromper OFF   cambia un byte en ese desplazamiento absoluto, en cada respuesta que lo cruce: prueba la huella.
  --registro F      anota «método ruta rango» de cada pedido (las pruebas comprueban qué se pidió).
"""
import argparse, hashlib, http.server, os, sys, threading, time

ap = argparse.ArgumentParser()
ap.add_argument("--mapa", action="append", default=[], help="dueño/repo=carpeta")
ap.add_argument("--puerto", type=int, default=0)
ap.add_argument("--limite-mbs", type=float, default=0)
ap.add_argument("--limite-repo", action="append", default=[], help="dueño/repo=MB/s: tope de velocidad propio de ese repositorio (sustituye a --limite-mbs)")
ap.add_argument("--cortar-en", type=int, default=0)
ap.add_argument("--corromper", type=int, default=-1)
ap.add_argument("--registro", default="")
ap.add_argument("--puerto-archivo", default="")
a = ap.parse_args()

MAPA = {}
for m in a.mapa:
    repo, carpeta = m.split("=", 1)
    MAPA[repo.strip("/")] = os.path.realpath(carpeta)
LIMITES = {}
for m in a.limite_repo:
    r, v = m.split("=", 1)
    LIMITES[r.strip("/")] = float(v)
LOCK = threading.Lock()
CORTADOS = set()


def repo_de(path):
    partes = path.split("?")[0].lstrip("/").split("/")
    return partes[0] + "/" + partes[1] if len(partes) >= 2 else ""


def resolver(path):
    """/<dueño>/<repo>/resolve/<rev>/<ruta…> → archivo local, solo dentro de la carpeta del mapa."""
    partes = path.split("?")[0].lstrip("/").split("/")
    if len(partes) < 5 or partes[2] != "resolve":
        return None
    repo = partes[0] + "/" + partes[1]
    raiz = MAPA.get(repo)
    if raiz is None:
        return None
    destino = os.path.realpath(os.path.join(raiz, *partes[4:]))
    if not destino.startswith(raiz + os.sep) or not os.path.isfile(destino):
        return None
    return destino


def etag_de(f):
    st = os.stat(f)
    return '"' + hashlib.sha1(("%d-%d" % (st.st_size, int(st.st_mtime))).encode()).hexdigest()[:16] + '"'


def anotar(linea):
    if a.registro:
        with LOCK:
            with open(a.registro, "a") as r:
                r.write(linea + "\n")


class H(http.server.BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def _cabeceras(self, code, size, ini, total, f):
        self.send_response(code)
        self.send_header("ETag", etag_de(f))
        self.send_header("Accept-Ranges", "bytes")
        self.send_header("Content-Length", str(size))
        if code == 206:
            self.send_header("Content-Range", "bytes %d-%d/%d" % (ini, total - 1, total))
        self.end_headers()

    def do_HEAD(self):
        f = resolver(self.path)
        anotar("HEAD %s" % self.path)
        if not f:
            self.send_error(404); return
        self._cabeceras(200, os.path.getsize(f), 0, os.path.getsize(f), f)

    def do_GET(self):
        f = resolver(self.path)
        rango = self.headers.get("Range")
        anotar("GET %s %s" % (self.path, rango or "-"))
        if not f:
            self.send_error(404); return
        total = os.path.getsize(f)
        ini, code = 0, 200
        if rango and rango.startswith("bytes="):
            ini = int(rango.split("=")[1].split("-")[0])
            if ini >= total:
                self.send_response(416); self.send_header("Content-Range", "bytes */%d" % total); self.send_header("Content-Length", "0"); self.end_headers(); return
            code = 206
        self._cabeceras(code, total - ini, ini, total, f)
        with LOCK:
            cortar = a.cortar_en and f not in CORTADOS
            if cortar:
                CORTADOS.add(f)
        limite = LIMITES.get(repo_de(self.path), a.limite_mbs)
        enviado, t0 = 0, time.time()
        try:
            with open(f, "rb") as fh:
                fh.seek(ini)
                while True:
                    b = fh.read(1 << 20)
                    if not b:
                        break
                    if a.corromper >= 0 and ini + enviado <= a.corromper < ini + enviado + len(b):
                        b = bytearray(b); b[a.corromper - ini - enviado] ^= 0xFF; b = bytes(b)
                    if cortar and enviado + len(b) > a.cortar_en:
                        self.wfile.write(b[: a.cortar_en - enviado]); self.wfile.flush()
                        self.close_connection = True
                        self.connection.close()
                        return
                    self.wfile.write(b); enviado += len(b)
                    if limite:
                        previsto = enviado / (limite * 1e6)
                        espera = previsto - (time.time() - t0)
                        if espera > 0:
                            time.sleep(espera)
        except (BrokenPipeError, ConnectionResetError):
            pass

    def log_message(self, *x):
        pass


srv = http.server.ThreadingHTTPServer(("127.0.0.1", a.puerto), H)
puerto = srv.server_address[1]
if a.puerto_archivo:
    with open(a.puerto_archivo, "w") as pf:
        pf.write(str(puerto))
print("PUERTO %d" % puerto, flush=True)
try:
    srv.serve_forever()
except KeyboardInterrupt:
    pass
