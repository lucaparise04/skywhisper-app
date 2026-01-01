# Audios de prueba

Las pruebas usan 49 audios: 20 en `silencio/` (silencio, ruido, clics y sílabas sueltas) y 29 en `cortas/` (frases y palabras sueltas).
**No vienen en el repositorio.** Se hicieron con las voces del sistema de macOS (`say`), y la licencia de macOS no permite publicarlas
ni repartirlas. Se generan en tu Mac, siempre iguales, con:

```bash
scripts/banco/generar-audios.sh
```

Hacen falta `say` y `afconvert` (vienen con macOS) y Python con `numpy`. Sin ellos el guion sale con el código 3 y lo dice, y las pruebas
que los usan se saltan diciéndolo; el resto de `swift test` corre entero.

Los textos que dice cada audio de `cortas/` están en `cortas/frases.txt`. Los audios generados no entran en git (`*.wav` está ignorado).
