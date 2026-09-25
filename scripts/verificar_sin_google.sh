#!/usr/bin/env bash
# Audita las dependencias reales del APK, incluidas las transitivas.
set -euo pipefail
if ! command -v rg >/dev/null 2>&1; then
  echo 'Instala ripgrep (rg) para auditar las dependencias.' >&2
  exit 1
fi
project_root="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
report="$(mktemp)"
trap 'rm -f "$report"' EXIT
cd "$project_root/android"
./gradlew :app:dependencies --configuration debugRuntimeClasspath --console=plain > "$report"
if rg -n 'com\.google\.(firebase|android\.gms):|com\.pushwoosh:pushwoosh-firebase|FAILED' "$report"; then
  echo 'No se pudo certificar un árbol resuelto sin Firebase ni Google Play Services.' >&2
  exit 1
fi
echo 'Dependencias resueltas: sin Firebase ni Google Play Services.'
