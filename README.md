# SkyWhisper

**Dictado por voz para Mac: mantén una tecla, habla, suelta. El texto, ya limpio, aparece donde estás escribiendo.**

🇪🇸 Español (esta página) · [🇮🇹 Italiano](README.it.md) · [🇬🇧 English](README.en.md)

---

## Qué es

SkyWhisper es una app para Mac con icono en la barra de menú y, por diseño, también con ventana propia e icono en el Dock. La usas en cualquier otra app: un mensaje, un correo, un documento, la terminal.
Todo el reconocimiento de voz y la limpieza del texto ocurren **en tu Mac**: tu voz no se manda a ningún servidor.
Es gratuita y su código es abierto, con licencia MIT. La creó Luca Parise (mira «Creada por Luca Parise»).

## Qué hace

- **Dicta en cualquier app.** Mantén pulsado el ⌘ derecho, habla y suelta: SkyWhisper pega el texto donde está el cursor.
  Después devuelve al portapapeles lo que habías copiado antes.
- **Manos libres.** Toca dos veces la tecla para empezar a grabar sin mantenerla; tócala otra vez para parar.
  Con **Esc** cancelas y no se pega nada. Un toque sin querer, demasiado corto, se ignora.
- **Limpia el texto.** Quita muletillas como «eh» o «este» (medido sobre dictado en español; no todas: «bueno» u «o sea» pueden quedarse, y «este» al principio de la frase también) y arregla la puntuación, sin contestar a lo que dices y sin
  cambiar tus palabras. Para no hacerte esperar, la limpieza tiene un plazo: con el Mac muy ocupado puede no llegar a tiempo y entonces se pega el texto sin limpiar (en una prueba con el Mac muy cargado, 0 de 30 dictados se limpiaron). Puedes apagar la limpieza y editar sus instrucciones.
- **Español, italiano e inglés.** Reconoce solo el idioma de cada dictado entre esos tres.
- **¿Te rectificas hablando?** Si dices «a las seis, no, a las siete», se pega «a las siete».
- **Tu diccionario.** Añade nombres propios y términos técnicos, y las sustituciones que quieras: SkyWhisper las aplica en cada dictado. Si corriges
  una palabra a mano, puede recordarla.
- **Una ventana propia.** *Biblioteca* con todos tus dictados (con búsqueda, copiar, volver a escuchar el audio y el texto en bruto junto al limpio),
  diccionario, estilo de la limpieza, ajustes y registro de funcionamiento.
- **Arranca sola al encender**, si quieres, y puedes cambiar la tecla del dictado.

## Cómo se ve

**Inicio: listo para dictar, con tu día de un vistazo**

![Inicio: listo para dictar, con tu día de un vistazo](docs/capturas/inicio-es.png)

**La píldora mientras hablas**

![La píldora mientras hablas](docs/capturas/pildora-escuchando-es.png)

**Biblioteca: todos tus dictados, con su audio y lo que se limpió**

![Biblioteca: todos tus dictados, con su audio y lo que se limpió](docs/capturas/biblioteca-es.png)

**Diccionario: palabras y reemplazos que aprende de tus correcciones**

![Diccionario: palabras y reemplazos que aprende de tus correcciones](docs/capturas/dic-reemplazos-es.png)

**Bienvenida: trae tus datos de WhisperMax en un paso**

![Bienvenida: trae tus datos de WhisperMax en un paso](docs/capturas/importar-whispermax-es.png)

*Capturas hechas con la propia app y con datos de ejemplo.*

## Por qué existe

SkyWhisper nació para dictar a diario en español, italiano e inglés con tres ideas fijas:

- **Todo en tu Mac.** El reconocimiento de voz y la limpieza del texto corren en local: sin servidor, sin cuenta, sin telemetría.
- **Sin tope diario.** No depende de un servicio en la nube, así que no hay una cuota de dictados que se agote.
- **Gratis y abierto.** El código está aquí: puedes leerlo, compilarlo y cambiarlo (licencia MIT).

Se comparte para que otras personas que dictan a diario puedan usarla y, si ya usan WhisperMax, traigan lo que tienen hecho (su diccionario y su historial) sin empezar de cero.

## ¿Vienes de WhisperMax?

Puedes traer a SkyWhisper lo que ya tienes hecho en WhisperMax. Está dentro de la propia app: no hay que instalar nada más ni escribir órdenes.

**Qué trae**

- **Tu diccionario:** las sustituciones y las palabras del vocabulario. Solo añade: lo que SkyWhisper ya tenía no se pisa, y una palabra repetida entra una sola vez.
- **Tu instrucción de limpieza**, guardada y **sin activar** (la puedes usar desde *Estilo*). Solo se guarda si SkyWhisper no tenía una.
- **Tu historial:** el texto de todos tus dictados, con su fecha y su duración. La duración es la real en los dictados cuyo audio se trae; en los demás se queda la que anotó WhisperMax.
- **Tus audios, si quieres:** la casilla viene apagada. Antes de traerlos, la app te dice cuánto ocupan y cuánto espacio libre tienes; si no caben, no los trae.

**Qué no trae**

- Tu clave de acceso y tu sesión de WhisperMax: viven en el Llavero de tu Mac y SkyWhisper no lo lee.
- Tu tecla, tu limpieza activada y la posición de la píldora (la barra flotante que aparece al dictar): lo tuyo en SkyWhisper no cambia.
- Las grabaciones que WhisperMax guardó sin llegar a transcribirlas (la vista previa te dice cuántas son; no se transcriben) ni los audios cuya duración no encaja con la de su dictado.

**Cómo se hace**

1. Instala SkyWhisper (mira «Cómo se instala»). Si en tu Mac está la carpeta de datos de WhisperMax (`~/Library/Application Support/WhisperMax/`), la bienvenida lo ofrece en su último paso con el botón **«Traer mis datos de WhisperMax»**. Más tarde, lo mismo está en *Ajustes → Datos de WhisperMax*.
2. Pulsa el botón. SkyWhisper **mira primero**, sin cambiar nada, y te enseña las cifras de cada parte.
3. Marca lo que quieras traer y pulsa **Traer**. Deja SkyWhisper abierta hasta que termine.
4. Lee el resumen: lo que entró, lo que ya estaba y lo que no se pudo traer. Cada parte entra entera o no entra.

**Con tu Claude Code (opcional)**

Si usas Claude Code, puedes pedirle que lo haga contigo. Copia y pega este mensaje:

```text
Quiero pasarme de WhisperMax a SkyWhisper en este Mac sin perder nada. Hazlo tú de principio a fin y explícame cada paso en palabras simples.
1. Comprueba que el Mac sirve: chip Apple (M1 o posterior), macOS 14 o posterior y al menos 5 GB libres. Si algo no cumple, para y dímelo.
2. Lee la portada de https://github.com/lucaparise04/skywhisper-app, sobre todo «¿Vienes de WhisperMax?», y sigue exactamente esos pasos.
3. Antes de nada, haz una copia de seguridad de ~/Library/Application Support/WhisperMax/ en una carpeta nueva de mi Escritorio. No escribas, no muevas y no borres nada dentro de la carpeta de WhisperMax, y no leas el Llavero.
4. Descarga el instalable de https://github.com/lucaparise04/skywhisper-app/releases/tag/v0.1.0, comprueba su huella con el archivo .sha256 que lo acompaña y ayúdame a instalarlo en Aplicaciones.
5. Ábrela y guíame en la bienvenida: los permisos (Micrófono, Accesibilidad y Monitorización de entrada) los doy yo; tú dime dónde hacer clic. En el último paso, que pulse «Traer mis datos de WhisperMax» y léeme las cifras de la vista previa antes de traer.
6. Comprueba que llegó todo: compara las cifras del resumen final con las de la vista previa y dímelas.
7. Cuando yo confirme que SkyWhisper dicta bien, cierra WhisperMax con «Salir de WhisperMax» y, si está en los Ítems de inicio, quítala de ahí. No la desinstales: eso lo decido yo.
```

**Lo que conviene saber**

- **WhisperMax no se toca.** SkyWhisper trabaja sobre una copia de sus archivos, nunca escribe en su carpeta y no abre su Llavero. Puedes repetirlo cuando quieras: la segunda vez no añade nada.
- **Los audios y los 30 días.** En una instalación nueva, SkyWhisper conserva el audio 30 días; por eso, al traer, **solo entran los audios de los últimos 30 días** y el resumen cuenta los demás. El texto de **todos** tus dictados entra siempre. Si quieres traer todos los audios, elige «Siempre» en *Ajustes → Audio guardado* **antes** de traer.
- **WhisperMax sigue abierta y usa la misma tecla (⌘ derecho).** Si dictas con las dos abiertas, el texto se pega dos veces. Para cerrarla: su icono en la barra de menús → **«Salir de WhisperMax»** (así se llama esa opción en su interfaz). Si tu tecla de SkyWhisper es otra, no se pisan. Al terminar de traer, la app te lo recuerda.
- **Ítems de inicio.** Según lo que vimos en la versión 0.1.3, WhisperMax no se añade sola a *Ajustes del Sistema → General → Ítems de inicio*. Si tú la pusiste ahí, quítala de esa lista para que no se abra al encender el Mac.
- **Si algo no cuadra,** no se toca nada: con datos de una versión de WhisperMax que SkyWhisper no entiende, o si WhisperMax estaba escribiendo en ese momento, la app te lo dice y no trae nada a medias.

**Qué se probó y qué no.** Con una WhisperMax inventada de 1.200 dictados y con una copia de solo lectura de una WhisperMax real (unos 10.000 dictados), entró el 100 % de las sustituciones, de las palabras (por clave) y del historial; repetirlo no añadió nada y la carpeta de WhisperMax quedó idéntica, archivo por archivo. **No comprobado:** versiones de WhisperMax distintas de la 0.1.3; macOS 14, 15 y 26; el aviso de «WhisperMax sigue abierta» con la app real abierta (se probó con una detección simulada); cómo se llama su opción de salir en otros idiomas de macOS; el botón con un clic real sobre la ventana (las pantallas se probaron sin ventana).

## Qué necesita

| | |
|---|---|
| **Mac** | Con **chip Apple Silicon** (M1 o posteriores). No funciona en Mac con procesador Intel. |
| **macOS** | **14 (Sonoma)** o posterior. Probado en macOS 27; macOS 14, 15 y 26: **no comprobado** todavía. |
| **Espacio en disco** | Unos **4,8 GB** libres en total, con 0,5 GB de margen incluidos: la app (0,4 GB) y los modelos, la voz (1,6 GB) y la limpieza del texto (2,3 GB). Antes de bajarlos, la bienvenida exige **4,4 GB libres además de la app**: los 3,9 GB de modelos más 0,5 GB de margen. En un Mac con **8 GB de memoria o menos** SkyWhisper entra en *modo Ligero*: baja solo la voz (la bienvenida exige 2,1 GB libres además de la app, unos 2,5 GB en total) y ordena el texto con reglas; la limpieza completa es opcional. En un Mac de 8 GB real: **no comprobado**. |
| **Internet** | Solo **la primera vez**, para bajar los modelos. Después, SkyWhisper funciona también sin conexión. |
| **Micrófono** | El del Mac o el de unos auriculares o AirPods. |

Por ahora SkyWhisper es solo para Mac con chip Apple; la versión para Windows está en preparación (sin fecha).

## Cómo se instala

Las descargas están en la sección *Releases* de este repositorio: <https://github.com/lucaparise04/skywhisper-app/releases>.

1. **Descarga** `SkyWhisper-<versión>-arm64.dmg` (unos 90 MB) de la última versión y comprueba que llegó entera (mira «Comprobar la descarga» más abajo).
2. **Abre el `.dmg` y arrastra SkyWhisper a la carpeta Aplicaciones** (`/Applications`) de esa misma ventana. Instálala ahí y no la abras desde el `.dmg` ni desde otra carpeta: en Aplicaciones solo un administrador puede cambiarle archivos. En el `.dmg` hay también una guía de «Primera vez» en español, italiano e inglés.
3. **Ábrela desde Aplicaciones.** La primera vez macOS dirá que no puede verificarla *(«Apple no pudo verificar que SkyWhisper esté libre de software malicioso»)*.
   Es normal: la app **no está notarizada por Apple**, porque la notarización exige una cuenta de desarrollador de pago y SkyWhisper es un proyecto gratuito.
   Para abrirla igualmente (una sola vez):
   - **macOS 15 o posterior:** *Ajustes del Sistema → Privacidad y seguridad*, baja hasta *Seguridad* y pulsa **«Abrir igualmente»** junto a SkyWhisper; escribe tu contraseña si te la pide.
     El botón aparece solo después de intentar abrir la app y está disponible durante aproximadamente una hora: si no lo ves, vuelve a abrir SkyWhisper e inténtalo otra vez.
   - **macOS 14 (Sonoma):** pulsa Control y haz clic sobre SkyWhisper → **Abrir** → **Abrir**. (O la misma ruta de Ajustes del Sistema de arriba.)
   - Si SkyWhisper te pide moverla a Aplicaciones, hazlo y ábrela otra vez desde allí.
   > **No comprobado:** estos pasos siguen lo que Apple documenta para cada versión; todavía no se han probado en una Mac real con macOS 14, 15 ni 26.
4. **La bienvenida** (seis pasos) hace el resto: comprueba que tu Mac sirve (chip de Apple, macOS 14 o posterior, espacio libre), **baja los modelos** (SkyWhisper se conecta a Hugging Face, a `huggingface.co` y a su red de descargas `*.hf.co`, solo para bajar los modelos y después no usa internet; puedes pausar, reanudar y seguir con el paso siguiente mientras baja),
   te guía por los **tres permisos**, te deja elegir **tu tecla de dictado** y **probar un dictado** antes de cerrar. Puedes volver a abrirla cuando quieras con *Primeros pasos…* en el menú de la barra.

**Comprobar la descarga.** Con el `.dmg` se descarga un archivo `.sha256`: es su huella (SHA-256). La misma suma está escrita en las notas de la versión y en el [CHANGELOG.md](CHANGELOG.md), y las tres tienen que coincidir. Para comprobar que el archivo llegó entero, abre Terminal en tu carpeta de descargas y escribe `shasum -a 256 -c SkyWhisper-<versión>-arm64.dmg.sha256`: debe contestar «OK».

## Los tres permisos (y por qué hacen falta)

macOS protege el micrófono y el control del ordenador: SkyWhisper tiene que pedirte tres permisos. **Los das tú, uno por uno**, en
*Ajustes del Sistema → Privacidad y seguridad*. Si falta alguno, la app te dice cuál y te lleva a la página correcta con un botón.

1. **Micrófono** — para escuchar tu voz mientras mantienes la tecla. El micrófono se abre **solo mientras mantienes la tecla** y nunca queda abierto de fondo.
2. **Accesibilidad** — para **pegar** el texto en la app donde escribes y para **cancelar con Esc**. Sin este permiso SkyWhisper entendería lo que dices, pero no podría escribirlo por ti ni cancelar con Esc.
3. **Monitorización de entrada** — para darse cuenta de cuándo pulsas **la tecla del dictado** (⌘ derecho), aunque estés trabajando en otra app. Es un permiso de *solo
   escucha*: con él la app no puede pulsar teclas por ti, y no guarda en disco lo que escribes.
   > Lo que sabemos y lo que no: el programa recibe las teclas que pulsas para reconocer la tecla del dictado, Esc y las combinaciones con la tecla del dictado, y guarda en memoria (no en disco) las últimas 256 pulsaciones para detectar fallos. Aparte de la descarga de los modelos, la app no tiene código que use la red.
   > Todo eso es lo que se lee en el código: **no lo hemos medido** con un instrumento independiente.

Puedes retirar cualquiera de estos permisos cuando quieras, en los mismos ajustes de macOS.

## Cómo se usa

| Gesto | Qué pasa |
|---|---|
| Mantén **⌘ derecho**, habla, suelta | El texto se pega donde está el cursor |
| **Doble toque** en ⌘ derecho | Manos libres: graba hasta que lo vuelvas a tocar |
| **Esc** (mientras graba) | Cancela: no se pega nada |
| ⌘ derecho + otra letra (por ejemplo ⌘C) | No graba: tus atajos funcionan como siempre |
| Un toque brevísimo y sin querer | Se ignora |

En los campos de contraseña y donde macOS activa la *entrada segura*, SkyWhisper no pega y te lo dice.

## Privacidad: tu voz no sale de tu Mac

- El reconocimiento de voz y la limpieza del texto usan **modelos que corren en tu Mac**. El programa que los ejecuta arranca dentro de un área de macOS
  (*sandbox*) con **el acceso a la red bloqueado**.
- La app **no tiene telemetría ni cuentas**: nadie sabe que la usas.
- La red se usa **solo para bajar los modelos** durante la instalación, de Hugging Face (`huggingface.co`) y de su red de descargas (`*.hf.co`: la descarga se redirige allí).
- Tus datos se quedan en la carpeta `~/Library/Application Support/SkyWhisper/`: ajustes, diccionario, historial (una base de datos SQLite) y los audios de los dictados.
  **En una instalación nueva el audio se conserva 30 días**; en los ajustes puedes elegir 90 o 7 días, siempre o nunca. Pasado el plazo se borra el audio; el texto se queda.
- **El paquete se comprueba a sí mismo.** Antes de arrancar el motor de voz, la app instalada comprueba el sello de firma de su propio paquete: si alguien cambió un archivo, no lo arranca y te lo dice en *Inicio*. **Límite:** no protege contra quien sustituya la app entera por otra firmada con otro certificado; por eso conviene descargarla solo de este repositorio e instalarla en Aplicaciones. Se probó con el motor real y 6 paquetes manipulados (los 6 se detuvieron); **no comprobado** con la app entera arrancando.
- Para borrarlo todo, usa la desinstalación desde la app (mira «Desinstalar»): a mano quedan restos.

## Preguntas frecuentes

**¿Funciona sin internet?** Sí, después del primer arranque. La red solo hace falta para bajar los modelos.

**¿Por qué macOS dice que no puede verificar la app?** Porque no está notarizada (mira «Cómo se instala»). El código fuente está en este repositorio.

**¿Puedo cambiar la tecla?** Sí, en los ajustes. La tecla de fábrica es ⌘ derecho.

**¿Pega también en apps raras?** Pega simulando ⌘V, así que funciona en las apps que aceptan «Pegar». Si una app no lo acepta, el texto queda igualmente en la Biblioteca.

**¿Me borra el portapapeles?** No: copia el texto, pega y devuelve al portapapeles lo que había antes.

**El texto sale mal.** Añade la palabra al *diccionario* o corrígela: SkyWhisper puede aprender de la corrección. Si crees que es un defecto, abre una incidencia (abajo).

**¿En qué idioma está la interfaz?** En **español, italiano o inglés**, según el idioma de tu Mac (el primero de tu lista de idiomas que SkyWhisper trae). Si tu Mac está en otro idioma (francés, alemán…), la interfaz sale en inglés. No hay un selector dentro de la app: se cambia con el idioma del Mac o, solo para SkyWhisper, en *Ajustes del Sistema → General → Idioma y región → Aplicaciones* (esto último: **no comprobado**). El idioma de **lo que dictas** es otra cosa: SkyWhisper lo reconoce solo entre español, italiano e inglés, o entre los que elijas en *Estilo → Mis idiomas*.

**¿Puedo usarla en un Mac con Intel?** No: los modelos de voz usan el chip Apple Silicon.

## Actualizar

SkyWhisper **no se actualiza sola** y no consulta internet para buscar versiones. Para actualizar:

1. Descarga el `.dmg` de la versión nueva desde *Releases*.
2. Cierra SkyWhisper (menú de la barra → *Salir de SkyWhisper*), abre el `.dmg` y arrastra SkyWhisper a Aplicaciones, **sustituyendo** la anterior.
3. Ábrela. Tus ajustes, diccionario, historial y audios, y los **modelos ya descargados**, se quedan como estaban en `~/Library/Application Support/SkyWhisper/`: no hay que bajar nada otra vez.

Si una versión nueva cambia cómo se guardan los datos, SkyWhisper hace antes una copia en la carpeta `respaldos` de su carpeta de datos; unos datos de una versión más nueva que la app no se tocan nunca.

**Permisos.** Todas las versiones se firman con el mismo certificado, así que macOS debería conservar los tres permisos. Lo comprobamos con dos compilaciones distintas firmadas igual (la firma, que es lo que macOS compara, salió idéntica); **no lo hemos probado con macOS real**.
Si tras actualizar falta un permiso, la app te lo dice: vuelve a darlo en *Ajustes del Sistema → Privacidad y seguridad*.

La versión 0.1.0 **no trae *Buscar actualizaciones***: se actualiza bajando la versión nueva desde *Releases*, como arriba.

## Desinstalar

**Desde la propia app (la única forma que lo quita todo):** *Ajustes → Desinstalar → «Desinstalar SkyWhisper…»*. El diálogo te enseña, con su tamaño, lo que se quita de tu carpeta de usuario: los modelos, tus dictados e historial con su audio, los ajustes, el diccionario y los registros, las preferencias, las cachés, el arranque al encender el Mac y la app (a la Papelera). Tienes:

- **«Quitar todo»**, o **«Quitar solo los modelos»** (para recuperar espacio; cuando abras la app otra vez, la bienvenida te ayuda a bajarlos);
- una casilla **«Conservar mis dictados e historial»**, que los deja en su carpeta por si la instalas otra vez;
- una casilla **«Quitar también mis permisos de SkyWhisper»**; si no la marcas, los permisos (Micrófono, Accesibilidad y Monitorización de entrada) quedan en la lista de *Ajustes del Sistema → Privacidad y seguridad* y los quitas tú desde allí.

Lo probamos sobre una carpeta de usuario de prueba: 28 archivos de SkyWhisper antes y 0 después, y la carpeta quedó como antes de la primera apertura. **No comprobado:** la casilla de quitar permisos sobre un Mac real.

**A mano**, si prefieres:

1. Cierra SkyWhisper desde la barra de menú.
2. Arrastra **SkyWhisper** desde la carpeta Aplicaciones a la Papelera.
3. Para borrar también tus datos y los modelos (varios GB): arrastra a la Papelera la carpeta `~/Library/Application Support/SkyWhisper/`.
   Se abre desde el Finder con **Ir → Ir a la carpeta…** pegando esa ruta.
4. **Lo que queda a mano.** Aunque hagas los pasos 1 a 3, quedan fuera de esa carpeta estos restos (los quita la desinstalación desde la app; para quitarlos tú, en el Finder con **Ir → Ir a la carpeta…**):
   - `~/Library/Preferences/com.scalasai.skywhisper.plist` (las preferencias);
   - `~/Library/Caches/com.scalasai.skywhisper` (cachés);
   - `~/Library/Saved Application State/com.scalasai.skywhisper.savedState` (el estado de las ventanas);
   - `~/Library/Logs/SkyWhisper` (registros) y, si existen, `~/Library/HTTPStorages/com.scalasai.skywhisper` y los informes de cierre `SkyWhisper-…` de `~/Library/Logs/DiagnosticReports`;
   - si activaste «arrancar al encender», su entrada en *Ajustes del Sistema → General → Ítems de inicio* (apágala antes de borrar la app).

   Son pocos archivos pequeños: en una de nuestras pruebas, una caché de la app pesó 2,2 MB. **Cómo lo sabemos:** la lista sale del código del desinstalador; en una carpeta de usuario de prueba, sin pantalla, la app no creó nada fuera de su carpeta de datos, así que estos restos **no los hemos medido en un Mac real**.
5. Opcional: en *Ajustes del Sistema → Privacidad y seguridad* quita SkyWhisper de las listas de Micrófono, Accesibilidad y Monitorización de entrada.

## Avisar de un problema o pedir algo

Abre una incidencia en la sección **Issues** de este repositorio: hay dos formularios listos, uno para errores y otro para ideas. No adjuntes nunca
audios ni textos personales. Para temas de seguridad lee [SECURITY.md](SECURITY.md).

## Para quien programa

- [docs/CONSTRUIR.md](docs/CONSTRUIR.md) — cómo compilar y probar la app.
- [docs/ARQUITECTURA.md](docs/ARQUITECTURA.md) — cómo está hecha.
- [CONTRIBUTING.md](CONTRIBUTING.md) — cómo contribuir.
- [CHANGELOG.md](CHANGELOG.md) — qué cambia en cada versión.
- [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md) — el software, los modelos y la tipografía de terceros, con sus licencias (la misma lista va también dentro de la app y del `.dmg`, con los enlaces adaptados a esa carpeta; no es el mismo archivo byte a byte).

## Creada por Luca Parise

SkyWhisper la creó Luca Parise.

- Instagram: <https://www.instagram.com/lucaparise.ai/>
- LinkedIn: <https://www.linkedin.com/in/lucaparisesarmiento>
- GitHub: <https://github.com/lucaparise04>

**¿Tienes una empresa?** Scalas AI automatiza procesos de empresa con inteligencia artificial: <https://scalasai.com>

## Licencia

SkyWhisper se publica con la **licencia MIT** ([LICENSE](LICENSE)): Copyright (c) 2026 Luca Parise.

**La marca.** El nombre «SkyWhisper» y su icono no están cubiertos por la licencia MIT (mira [TRADEMARK.md](TRADEMARK.md)): una versión modificada debe llevar otro nombre y otro icono.

Los componentes de terceros que usa SkyWhisper conservan sus propias licencias: [THIRD-PARTY-NOTICES.md](THIRD-PARTY-NOTICES.md).
