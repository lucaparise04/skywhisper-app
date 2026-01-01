#!/bin/zsh
# Genera la hoja de revisión del italiano para el usuario (docs/i18n/REVISION-ITALIANO.md). Ver scripts/i18n/revision.py.
set -e; cd "$(cd "$(dirname "$0")/../.." && pwd)"
exec python3 -I scripts/i18n/revision.py "$@"
