# Cómo compilar y probar SkyWhisper

> Para quien programa. Si solo quieres usar la app, lee el [README](../README.es.md).

## Lo que necesitas

- Un Mac con **Apple Silicon** y **macOS 14** o posterior.
- **Xcode** (o sus herramientas de línea de comandos) con **Swift 6**. El paquete usa `swift-tools-version:6.0` y el modo de lenguaje Swift 5.
- Nada más para compilar y correr las pruebas: el paquete **no tiene dependencias de terceros** en Swift.

## Compilar y correr las pruebas

```bash
git clone <este repositorio> SkyWhisper && cd SkyWhisper
swift build
swift test
```

`swift test` no necesita micrófono, teclado, ventanas ni el motor de voz: usa motores falsos y audios sintéticos.
Las pruebas que sí necesitan un motor real se saltan solas si no lo encuentran.

**Los audios de prueba no vienen en el repositorio** (se hicieron con las voces del sistema de macOS, cuya licencia no permite repartirlos): se generan en tu Mac con
`scripts/banco/generar-audios.sh` (hacen falta `say`, `afconvert` y Python con `numpy`; mira `Tests/Fixtures/LEEME.md`). Sin ellos, las pruebas que los usan se saltan diciéndolo.

> Comprobado sobre una copia exportada de este mismo código, con una carpeta de usuario vacía: `swift build` bien y `swift test` con 0 fallos
> (algunas pruebas saltadas: las del motor real y las que usan los audios de prueba).

## Armar la app (`.app`)

```bash
scripts/construir.sh <carpeta de salida> --adhoc
```

Deja `SkyWhisper-dev.app` en esa carpeta: la variante de **desarrollo** (`com.scalasai.skywhisper.dev`), con firma *ad-hoc* y el canal de pruebas.
Tarda un par de minutos (compila en modo `release`).

- **Con firma ad-hoc, macOS pierde los permisos en cada compilación** (el requisito de firma cambia con cada binario) y tendrás que volver a dárselos. Para
  que se conserven hay que firmar siempre con el mismo certificado: `scripts/firma/crear-certificado.sh` crea uno **propio** en un llavero **propio** del
  proyecto (no toca tu llavero de sesión) y `scripts/construir.sh <carpeta> --dev` firma con él.
- Sin banderas, `scripts/construir.sh <carpeta>` arma la variante instalada (`com.scalasai.skywhisper`), que exige ese certificado.
- La app no está notarizada (no hay cuenta de desarrollador de pago): al abrirla macOS pedirá permiso (*Ajustes del Sistema → Privacidad y seguridad → Abrir igualmente*).

## Armar el instalable (`.dmg`)

Es lo que se descarga de *Releases*: la app con su motor de voz dentro, firmada, en un `.dmg`.

```bash
scripts/instalable/construir-instalable.sh
```

Hace seis cosas seguidas: crea (una vez) un certificado de distribución propio, calcula el manifiesto de modelos, arma la app con su motor embebido (compila en `release`), la firma de dentro afuera, la empaqueta en un `.dmg` y lo verifica. Deja el resultado en `.tmp/instalable/`: `SkyWhisper.app`, `SkyWhisper-<versión>-arm64.dmg` y su `.sha256`. Tarda unos 3 minutos en un MacBook de Apple Silicon.

Necesita:

- [`uv`](https://docs.astral.sh/uv/), internet (baja el Python autónomo de `scripts/instalable/versiones.conf` y las ruedas de `Engine/requirements.lock`, comprobando su huella) y `hdiutil`, que ya trae macOS;
- los dos modelos ya bajados en una carpeta (`--models`, o `SW_MODELOS`), para calcular el manifiesto y hacer las comprobaciones de la verificación;
- **no está notarizado**: `scripts/instalable/notarizar.sh` existe, pero exige una cuenta de desarrollador de pago y no se ha usado.

El `.app` y la raíz del `.dmg` llevan `LICENSE.txt` (la licencia MIT y el aviso de que el nombre y el icono de SkyWhisper no entran en ella). El `.dmg` se firma con el certificado de distribución y su `.sha256` se calcula después de firmar.

La versión sale del archivo `VERSION`. `scripts/instalable/verificar-instalable.sh` repite las comprobaciones sobre el `.app` y el `.dmg` ya hechos (firma del `.app` y del `.dmg`, sello del paquete, versión mínima de macOS, motor aislado sin red, tamaño, huella, licencias).

Los textos de la interfaz (español, italiano e inglés) se comprueban con `scripts/i18n/verificar.sh` (`catalogo`, `literales`, `pantallas`); `scripts/instalable/verificar-textos.sh` hace lo mismo sobre la `.app` armada.

## El motor de voz (opcional para programar)

La app dicta de verdad solo con el ayudante de Python y sus modelos. Para compilar y probar el resto no hace falta.

```bash
scripts/engine/instalar.sh        # crea el entorno del ayudante con `uv` y copia el modelo de voz
scripts/engine/probar-motor.sh    # las pruebas del ayudante, con el intérprete de ese entorno
```

`instalar.sh` necesita:

- [`uv`](https://docs.astral.sh/uv/) instalado (crea un Python 3.12 y instala las ruedas de `Engine/requirements.lock` con `--require-hashes`);
- el modelo `mlx-community/whisper-large-v3-turbo` **ya descargado** en la caché de Hugging Face (`~/.cache/huggingface/hub`): el guion lo **copia**, no lo descarga;
- unos 25 GiB libres en disco (comprueba el espacio antes de empezar; el valor está en `scripts/limites.env`).

**Los modelos de la app.** La app compilada no usa esa carpeta: en su bienvenida baja los modelos por sí misma desde `huggingface.co`, con la revisión y la huella de cada archivo que fija `assets/modelos/Models.json` (voz: `mlx-community/whisper-large-v3-turbo`; limpieza del texto: `mlx-community/Qwen3-4B-Instruct-2507-4bit`).
Para programar contra el motor con `instalar.sh` hay que dejar antes el modelo de voz en la caché de Hugging Face con tu herramienta habitual (por ejemplo, la de línea de órdenes de `huggingface_hub`, con la revisión de `Models.json`). **No lo hemos comprobado en una máquina limpia.**
El modelo de limpieza no lo instala `instalar.sh`: sin él, la app limpia solo por reglas (es lo que hace el modo Ligero).

Las carpetas de datos de desarrollo se pueden cambiar con la variable `SW_DATOS`.

## Las licencias de terceros

`THIRD-PARTY-NOTICES.md` lo genera un guion a partir de `Engine/requirements.lock`; no se edita a mano.

## Si algo falla

- ¿`swift build` se queja del modo de lenguaje? Comprueba `swift --version` (hace falta Swift 6).
- ¿Un permiso se pierde tras cada compilación? Es la firma ad-hoc: mira «Armar la app».
