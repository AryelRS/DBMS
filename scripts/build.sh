#!/usr/bin/env bash
# Compila Android desde cualquier directorio, incluidas rutas con espacios.
set -euo pipefail

usage() {
  cat <<'EOF'
Uso: scripts/build.sh [debug|release] [apk|appbundle]

  debug apk          APK de depuración (predeterminado).
  release apk        APK de distribución con firma propia.
  release appbundle  Android App Bundle (.aab) con firma propia.
  -h, --help         Muestra esta ayuda.

Requiere Flutter en PATH, JDK y Android SDK configurados.
Para release, configura DBMS_ANDROID_KEYSTORE, DBMS_ANDROID_STORE_PASSWORD,
DBMS_ANDROID_KEY_ALIAS y DBMS_ANDROID_KEY_PASSWORD en el entorno.
DBMS_ANDROID_KEYSTORE debe ser una ruta absoluta a un archivo existente.
No cambia la versión, instala la app ni publica artefactos.
EOF
}

fail() {
  printf 'Error: %s\n' "$*" >&2
  exit 1
}

if [[ ${1:-} == --help || ${1:-} == -h ]]; then
  usage
  exit 0
fi
(( $# <= 2 )) || fail 'Demasiados argumentos. Consulta --help.'
mode=${1:-debug}
format=${2:-apk}
case "$mode:$format" in
  debug:apk|release:apk|release:appbundle) ;;
  *) fail 'Combinación no admitida. Usa debug apk, release apk o release appbundle.' ;;
esac

project_root="$(CDPATH= cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$project_root"
command -v flutter >/dev/null 2>&1 || fail 'No se encontró flutter en PATH.'

if [[ $mode == release ]]; then
  for name in DBMS_ANDROID_KEYSTORE DBMS_ANDROID_STORE_PASSWORD DBMS_ANDROID_KEY_ALIAS DBMS_ANDROID_KEY_PASSWORD; do
    [[ -n ${!name:-} ]] || fail "Falta la variable de firma $name."
  done
  [[ $DBMS_ANDROID_KEYSTORE == /* && -f $DBMS_ANDROID_KEYSTORE ]] ||
    fail 'DBMS_ANDROID_KEYSTORE debe apuntar a un archivo existente mediante una ruta absoluta.'
fi

printf 'Compilando DBMS: %s (%s)…\n' "$format" "$mode"
flutter pub get
flutter build "$format" "--$mode" --no-pub

if [[ $format == apk ]]; then
  artifact="$project_root/build/app/outputs/flutter-apk/app-$mode.apk"
else
  artifact="$project_root/build/app/outputs/bundle/release/app-release.aab"
fi
[[ -s $artifact ]] || fail 'La compilación terminó, pero no se encontró el artefacto esperado.'
printf '\nArtefacto generado: %s\n' "$artifact"
