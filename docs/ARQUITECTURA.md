# Arquitectura de SkyWhisper

> Para quien quiere entender o tocar el código. Si solo quieres usar la app, lee el [README](../README.es.md).

SkyWhisper es una app nativa de macOS (Swift, sin `.xcodeproj`: un paquete de Swift Package Manager) que vive en la barra de menú. Dicta en
cualquier app: mantienes una tecla, hablas, sueltas, y el texto limpio se pega donde está el cursor. La transcripción y la limpieza son locales.

## El camino de un dictado

```
tecla ──► KeyGesture ──► DictationController ──► MicAudioSource ──► WAV de 16 kHz mono
(tap de solo escucha)    (orquesta, cola FIFO)    (AVAudioEngine)          │
                                                                          ▼
 historial ◄── Paster ◄── limpieza ◄── correcciones ◄── SpeechGate ◄── ayudante del motor (Python)
 (SQLite)    (⌘V sintético) (modelo o reglas) (diccionario,    (¿hubo voz?)   mlx-whisper + modelo de limpieza,
                                               nombres,                       por líneas de JSON, sin red
                                               rectificaciones)
```

1. **La tecla.** `SkyWhisperPlatform/HotkeyTap` crea un `CGEventTap` de **solo escucha** para la tecla (Monitorización de entrada) y otro **activo**, solo mientras graba, para Esc (necesita Accesibilidad); `HotkeyDecoder` traduce los eventos crudos a eventos de tecla
   y `SkyWhisperCore/KeyGesture` es la máquina de estados del gesto: mantener, doble toque (manos libres), Esc, tocar de más. Toda decisión de tiempo
   usa la **marca de tiempo del evento**, no la hora a la que corre el manejador, y el reloj se inyecta: así las pruebas no dependen de la carga del Mac.
2. **El audio.** `MicAudioSource` abre el micrófono al bajar la tecla y lo cierra al soltar (nunca queda abierto de fondo), y convierte a 16 kHz mono con
   un único conversor que se conserva entre bloques.
3. **El motor.** `EngineClient` lanza el ayudante de Python (`Engine/skywhisper_engine.py`) y habla con él por entrada y salida estándar, una petición y una
   respuesta por línea de JSON. Lo lanza dentro de `sandbox-exec` con la **red denegada**. Si se cuelga o muere, lo relanza y cada petición tiene su plazo. En la app instalada, antes de cada lanzamiento comprueba el sello de firma del paquete (`BundleSeal`): si no valida, no lo lanza y la salud pasa a «alterado».
4. **La puerta de voz.** `SpeechGate` decide, con las señales que el ayudante saca del audio y de Whisper, si lo devuelto es un dictado o es «no te escuché»
   (silencio, ruido, un clic). Es lógica pura, sin AppKit.
5. **Las correcciones.** En este orden: sustituciones exactas del diccionario (`ReplacementApplier`), nombres propios mal escritos (`NameCorrector`, que
   nunca toca una palabra que existe en castellano, italiano o inglés) y rectificaciones habladas (`SelfCorrector`: «a las seis, no, a las siete» → «a las siete»).
6. **La limpieza.** `Cleanup` **nunca lanza**: siempre devuelve un texto pegable. Usa el modelo de lenguaje local si hace falta y llega a tiempo; `CleanupGuard`
   comprueba que lo que devolvió es el mismo texto limpiado y no una respuesta, un rechazo o una traducción; si no, o si se acaba el tiempo
   (`CleanupBreaker` deja de esperar al modelo si vence muchas veces seguidas), se pega la versión por reglas (`RuleCleaner`, que solo toca espacios y signos).
7. **El pegado.** `Paster` guarda el portapapeles entero (todos sus tipos), pone el texto como transitorio, envía ⌘V, espera a que la app lo lea y restaura.
   Con entrada segura (campos de contraseña) no pega ni toca nada.
8. **El historial.** `HistoryStore` guarda la fila en SQLite (WAL, búsqueda de texto completo con FTS5). Si falla, `HistoryOutbox` la conserva en una cola
   para no perder el dictado, y un fallo del historial nunca impide pegar.

## Los cinco destinos del paquete

| Destino | Qué es | Depende de |
|---|---|---|
| `SkyWhisperCore` | Toda la lógica: gesto, controlador, motor (cliente), limpieza, correcciones, historial, ajustes, modelos de la ventana. **No conoce AppKit**: `swift test` corre sin micrófono, sin teclado y sin ventanas. | — |
| `SkyWhisperPlatform` | Lo que toca el sistema: el tap de teclas, el micrófono, el portapapeles, Accesibilidad, el corrector ortográfico, los permisos y `BundleSeal`, que comprueba el sello de firma del paquete. | Core |
| `SkyWhisperInstall` | La instalación: la descarga de los modelos con su huella comprobada (`ModelDownloader`, **la única parte que usa la red**), la medida del disco, el guion de la bienvenida, la desinstalación y el importador «Traer mis datos de WhisperMax» (`WhisperMaxImport/`: trabaja sobre una copia de los archivos de WhisperMax, nunca escribe en su carpeta y no lee su Llavero). | Core |
| `SkyWhisper` | La app: `AppDelegate`, el icono y menú de la barra, la píldora, la ventana principal (SwiftUI) y las herramientas de desarrollo de la línea de comandos. | Core, Platform, Install |
| `SkyWhisperFixture` | Una ventana de prueba (un campo de texto, un contador de teclas, un modo de entrada segura) que hace de «app de destino» en las pruebas de punta a punta. No forma parte de la app. | Platform |

## El ayudante del motor (`Engine/`)

Python, con un entorno recortado y fijado por hashes (`Engine/requirements.lock`, sin PyTorch, numba ni SciPy). Hace dos cosas con MLX: transcribir con
`mlx-whisper` y limpiar con un modelo de lenguaje pequeño. El protocolo, por línea de JSON, tiene estas operaciones: `hello`, `warm`, `transcribe`,
`count_tokens`, `clean`, `cancel` y `shutdown`; todas llevan un `id` y se contestan con el mismo `id`. Su registro nunca lleva texto de dictados: solo códigos y números.
El texto completo del protocolo está en la cabecera de `Engine/skywhisper_engine.py`.

## Dónde guarda las cosas

La app instalada usa `~/Library/Application Support/SkyWhisper/` (la variante de desarrollo, `SkyWhisper-dev/`):

| Ruta | Contenido |
|---|---|
| `settings.json` | Ajustes, diccionario (vocabulario y sustituciones) y estilo de la limpieza. Un solo escritor (`SettingsController`), escritura atómica y copias de lo ilegible. |
| `history.sqlite` | El historial de dictados. |
| `recordings/` | El audio de cada dictado (según la retención elegida en los ajustes). |
| `Models/` | Los modelos de voz y de limpieza. |
| `engine/` | El entorno de Python del ayudante. |
| `logs/` | Registro con rotación (modo 600). **Nunca lleva texto de dictados ni del diccionario.** |

La carpeta se crea con modo 700 y los archivos con 600.

## Principios que el código respeta (y las pruebas vigilan)

- **Nada sale del Mac.** La app no tiene telemetría y el ayudante corre con la red denegada. Solo la descarga de los modelos (`ModelDownloader`, hacia `huggingface.co`) usa la red, y solo al instalar.
- **El registro no lleva texto de nadie.** Solo números y códigos cortos.
- **El portapapeles del usuario se respeta.** Se restaura entero y no se pisa si cambió mientras tanto; si es demasiado grande para guardarlo, no se toca.
- **La limpieza nunca inventa.** Solo puede quitar muletillas y arreglar signos; si el modelo se desvía, se descarta.
- **Todo lo que depende del tiempo usa un reloj inyectado**, y lo que depende del sistema se esconde detrás de un protocolo con una versión falsa para las pruebas.

## Variantes de la app

`scripts/construir.sh` arma dos: la **instalada** (`com.scalasai.skywhisper`) y la de **desarrollo** (`com.scalasai.skywhisper.dev`, con `-DSW_E2E`).
Solo la de desarrollo trae el *canal de pruebas* (un socket Unix en modo 600 que acepta órdenes en JSON para las pruebas de punta a punta); la instalada
no lleva ese código ni sus cadenas.

## Las pruebas

- `swift test`: pruebas de XCTest de Core y de Platform. Los motores son falsos (`Tests/Fixtures/*_engine.py`) y los audios de prueba son
  **sintéticos** (silencios, ruido y frases inventadas dichas por la voz del sistema): ninguna voz de nadie. No vienen en el repositorio: se generan con `scripts/banco/generar-audios.sh` (mira `Tests/Fixtures/LEEME.md`).
- `Tests/Engine/`: pruebas en Python del ayudante; se corren con el intérprete del entorno del ayudante (`scripts/engine/probar-motor.sh`).
- Hay pruebas que solo se ejecutan si existe un motor real instalado en la máquina; sin él, se saltan solas.
