# Registro de cambios

Formato basado en [Keep a Changelog](https://keepachangelog.com/es-ES/1.1.0/). Cada versión dice qué se añade, qué cambia y qué se arregla.

## [0.1.0] - 2026-12-17

Primera versión pública (versión preliminar, *pre-release*).

### Añadido
- Dictado por voz en la barra de menú: mantener ⌘ derecho, hablar y soltar pega el texto limpio donde está el cursor; el portapapeles se restaura.
- Manos libres con doble toque; Esc cancela; un toque sin querer se ignora.
- Transcripción local en español, italiano e inglés, con detección del idioma de cada dictado.
- Limpieza del texto con un modelo de lenguaje local (o por reglas si no llega a tiempo), con una red de seguridad que descarta respuestas y traducciones.
- Diccionario (vocabulario y sustituciones), corrección de nombres propios, rectificaciones habladas («a las seis, no, a las siete») y aprendizaje de las correcciones del usuario.
- Ventana principal con la Biblioteca de dictados (búsqueda de texto completo, copiar, volver a pegar, escuchar el audio), diccionario, estilo, ajustes y registro.
- Tecla del dictado configurable, arranque al encender y retención del audio a elegir.
- **Traer mis datos de WhisperMax**, en la bienvenida y en Ajustes: trae el diccionario, la instrucción de limpieza (sin activarla), el historial y, si quieres, los audios. Mira antes de traer, no toca WhisperMax, entra entero o no entra y se puede repetir sin duplicar nada.
- Licencia MIT (`LICENSE`); el nombre «SkyWhisper» y su icono no entran en ella (`TRADEMARK.md`). `LICENSE.txt` viaja dentro de la app y del `.dmg`.
- **Retención del audio:** en una instalación nueva el audio se conserva 30 días; los demás plazos (90 o 7 días, siempre, nunca) se eligen en Ajustes. Un `settings.json` que ya existe conserva su valor.
- El paquete instalado comprueba su propio sello de firma antes de arrancar el motor de voz: si alguien cambió un archivo, no lo arranca y lo dice en Inicio.
- El `.dmg` va firmado y su suma SHA-256 se calcula después de firmar.
- Los audios de prueba no se reparten: se generan con `scripts/banco/generar-audios.sh` (mira `Tests/Fixtures/LEEME.md`).

### Seguridad

- Los avisos de seguridad se mandan por el formulario privado de GitHub: mira [SECURITY.md](SECURITY.md).

### Descarga

- `SkyWhisper-0.1.0-arm64.dmg` · SHA-256: `cbe8b1c971983ee597bd57fa75af5f94cda450660fc228ee77030a0f8d5fa5fe`
