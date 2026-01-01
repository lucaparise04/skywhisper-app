# Ventana del DMG

- `fondo.png` — fondo de 660×400 con la flecha «arrastra», sin texto. Lo genera `scripts/instalable/generar-fondo.py` (solo biblioteca estándar).
- `DS_Store` — posiciones de los iconos y fondo de la ventana. Se guardó **una vez** y `empaquetar.sh` solo lo copia como `.DS_Store`: el
  guion de construcción no usa Finder ni AppleScript.
- `Primera vez · Prima volta · First time.html` — guía de primera apertura (es, it, en), autocontenida.

Cómo se hizo `DS_Store` (herramienta de una sola vez, no forma parte de la construcción): en un entorno virtual temporal,
`uv pip install dmgbuild`; con una carpeta de maqueta (una `SkyWhisper.app` vacía y el `.html`), `python -m dmgbuild -s scripts/instalable/ajustes-dmg.py SkyWhisper plantilla.dmg`;
se monta `plantilla.dmg` y se copia su `.DS_Store`. Ese archivo guarda el fondo como `.background.png` en la raíz del volumen (nombre que usa `empaquetar.sh`).
**No se miró la ventana en pantalla** (sin ventanas en el Air): solo se comprobó que el DMG trae `.DS_Store` y `.background.png` y que `ds_store` lee las tres posiciones.
