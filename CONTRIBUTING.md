# Cómo contribuir a SkyWhisper

Gracias por querer ayudar. Este documento es corto a propósito.

> **Licencia.** SkyWhisper se publica con la licencia MIT ([LICENSE](LICENSE)). Al mandar un cambio aceptas que se publique bajo esa misma licencia.
> El nombre «SkyWhisper» y su icono no entran en ella (mira [TRADEMARK.md](TRADEMARK.md)).

## Antes de empezar

1. **Abre una incidencia** (*Issues*) con lo que quieres cambiar y por qué. Para un error, usa la plantilla de errores; para una idea, la de ideas.
2. Lee [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md) y [docs/CONSTRUIR.md](docs/CONSTRUIR.md).

## Lo que se pide a un cambio

- **Que `swift build` y `swift test` pasen**, sin saltar pruebas que antes corrían. Un arreglo de error trae **una prueba que falla antes del arreglo y pasa después**.
- **Que las pruebas sepan fallar.** Si añades una comprobación, enseña que con el defecto puesto a propósito la prueba se pone roja.
- **Sin red y sin telemetría.** SkyWhisper promete que la voz y el texto no salen del Mac. Un cambio que abra una conexión de red, mande datos fuera o
  guarde texto dictado en un registro no se acepta.
- **Sin datos personales.** Ni audios grabados por personas, ni transcripciones, ni diccionarios, ni correos, ni rutas de tu Mac, ni claves, en el código, en las pruebas, en las
  capturas ni en los mensajes de commit. Los audios de prueba son **sintéticos** y no se suben a git: se generan con `scripts/banco/generar-audios.sh` (mira `Tests/Fixtures/LEEME.md`).
- **Respeta las capas.** `SkyWhisperCore` no importa AppKit; lo que toca el sistema va en `SkyWhisperPlatform`, detrás de un protocolo con una versión falsa para las pruebas.
- **El portapapeles del usuario es sagrado.** Cualquier cambio en el pegado debe seguir restaurándolo entero.
- **Cambios pequeños y con un solo propósito.** Es más fácil de revisar y de deshacer.

## Cómo se manda un cambio

1. Haz un *fork* y una rama con un nombre que diga qué hace.
2. Haz tus commits con mensajes que digan **qué** y **por qué**.
3. Abre una *pull request* con la plantilla y enlaza la incidencia.
4. Una persona la revisa; puede pedirte cambios.

## Qué no entra

- Código, sonidos, imágenes o textos copiados de otras aplicaciones. Se puede **estudiar** cómo funciona algo y escribirlo con tus propias palabras y tu propio código; copiar, no.
- Dependencias nuevas sin licencia clara. Cada paquete nuevo de `Engine/requirements.lock` necesita su fila en los avisos de terceros.
