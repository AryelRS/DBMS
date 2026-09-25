#!/usr/bin/env python3
"""Destinos cifrados para las pruebas de conexión en dispositivo.

Las credenciales de prueba nunca se guardan en el repositorio. Se cifran con
AES-256-GCM usando una clave aleatoria única de este equipo, guardada en el
llavero de la sesión (Secret Service/GNOME Keyring). Solo si el llavero no está
disponible se usa un archivo de clave con permisos 0600, y se avisa.

Al ejecutar, el JSON descifrado no toca el disco del equipo ni se compila en el
APK: se envía por `adb exec-in` al almacenamiento privado de la app depurable
(`run-as`), y la prueba lo borra en cuanto lo lee.

Uso:
  scripts/secretos_pruebas.py guardar < destinos.json   # cifra y reemplaza
  scripts/secretos_pruebas.py editar                    # edita en tmpfs y vuelve a cifrar
  scripts/secretos_pruebas.py nombres                   # lista destinos sin secretos
  scripts/secretos_pruebas.py ejecutar -d <id> [--solo TEXTO] [-- args de flutter test]
"""
import argparse
import base64
import json
import os
import subprocess
import sys
import tempfile
from pathlib import Path

try:
    from cryptography.exceptions import InvalidTag
    from cryptography.hazmat.primitives.ciphers.aead import AESGCM
except ImportError:
    sys.exit("Falta el paquete Python «cryptography» (python3-cryptography).")

APP = "dev.aryel.dbms"
DEVICE_FILE = "files/prueba_conexiones.json"
CONFIG_DIR = Path(os.environ.get("XDG_CONFIG_HOME", Path.home() / ".config")) / "dbms-pruebas"
DATA_FILE = CONFIG_DIR / "destinos.enc"
KEY_FILE = Path(os.environ.get("XDG_DATA_HOME", Path.home() / ".local/share")) / "dbms-pruebas" / "clave"
MAGIC = b"DBMSP1"
AAD = b"dbms-pruebas/destinos/v1"
KEY_ATTRIBUTES = {"uso": "clave-destinos"}
ROOT = Path(__file__).resolve().parent.parent


def _keyring():
    try:
        import gi

        gi.require_version("Secret", "1")
        from gi.repository import Secret
    except (ImportError, ValueError):
        return None
    schema = Secret.Schema.new(
        "dev.aryel.dbms.pruebas",
        Secret.SchemaFlags.NONE,
        {"uso": Secret.SchemaAttributeType.STRING},
    )
    return Secret, schema


def _private_write(path: Path, data: bytes) -> None:
    """Escritura atómica con permisos 0600 en un directorio 0700."""
    path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    os.chmod(path.parent, 0o700)
    descriptor, temporary = tempfile.mkstemp(dir=path.parent, prefix=".tmp-")
    try:
        with os.fdopen(descriptor, "wb") as handle:
            handle.write(data)
            handle.flush()
            os.fsync(handle.fileno())
        os.chmod(temporary, 0o600)
        os.replace(temporary, path)
    except BaseException:
        Path(temporary).unlink(missing_ok=True)
        raise


def load_key(create: bool) -> bytes:
    keyring = _keyring()
    if keyring is not None:
        secret, schema = keyring
        try:
            stored = secret.password_lookup_sync(schema, KEY_ATTRIBUTES, None)
            if stored:
                return base64.b64decode(stored)
            if create and not KEY_FILE.exists():
                key = AESGCM.generate_key(bit_length=256)
                secret.password_store_sync(
                    schema,
                    KEY_ATTRIBUTES,
                    secret.COLLECTION_DEFAULT,
                    "DBMS: clave de los destinos de prueba",
                    base64.b64encode(key).decode(),
                    None,
                )
                print("Clave única generada y guardada en el llavero de la sesión.", file=sys.stderr)
                return key
        except Exception as error:  # Llavero bloqueado o sin sesión D-Bus.
            print(f"Aviso: llavero no disponible ({error}); se usa el archivo de clave.", file=sys.stderr)
    if KEY_FILE.exists():
        return base64.b64decode(KEY_FILE.read_bytes())
    if not create:
        sys.exit("No existe la clave de cifrado; guarda primero los destinos.")
    key = AESGCM.generate_key(bit_length=256)
    _private_write(KEY_FILE, base64.b64encode(key))
    print(f"Aviso: clave guardada en {KEY_FILE} (0600) porque no hay llavero.", file=sys.stderr)
    return key


def encrypt(config: dict) -> None:
    plaintext = json.dumps(config, ensure_ascii=False).encode()
    nonce = os.urandom(12)
    ciphertext = AESGCM(load_key(create=True)).encrypt(nonce, plaintext, AAD)
    _private_write(DATA_FILE, MAGIC + nonce + ciphertext)


def decrypt() -> dict:
    if not DATA_FILE.exists():
        sys.exit(f"No hay destinos cifrados en {DATA_FILE}.")
    blob = DATA_FILE.read_bytes()
    if not blob.startswith(MAGIC):
        sys.exit("El archivo de destinos no tiene un formato reconocido.")
    nonce, ciphertext = blob[len(MAGIC):len(MAGIC) + 12], blob[len(MAGIC) + 12:]
    try:
        plaintext = AESGCM(load_key(create=False)).decrypt(nonce, ciphertext, AAD)
    except InvalidTag:
        sys.exit("No se pudo descifrar: archivo alterado o clave distinta.")
    return json.loads(plaintext)


def validate(config) -> dict:
    if not isinstance(config, dict):
        sys.exit("El JSON debe ser un objeto con «destinos» y/o «tuneles».")
    for key in ("destinos", "tuneles"):
        if not isinstance(config.get(key, []), list):
            sys.exit(f"«{key}» debe ser una lista.")
    return config


def command_save(_args) -> None:
    encrypt(validate(json.load(sys.stdin)))
    print(f"Destinos cifrados en {DATA_FILE}.")


def command_edit(_args) -> None:
    runtime = os.environ.get("XDG_RUNTIME_DIR")
    if not runtime:
        sys.exit("XDG_RUNTIME_DIR no está definido; no se edita fuera de un tmpfs privado.")
    config = decrypt() if DATA_FILE.exists() else {"destinos": [], "tuneles": []}
    descriptor, path = tempfile.mkstemp(dir=runtime, prefix="dbms-pruebas-", suffix=".json")
    try:
        with os.fdopen(descriptor, "w") as handle:
            json.dump(config, handle, ensure_ascii=False, indent=2)
        subprocess.run([os.environ.get("EDITOR", "nano"), path], check=True)
        with open(path) as handle:
            encrypt(validate(json.load(handle)))
        print(f"Destinos cifrados en {DATA_FILE}.")
    finally:
        size = os.path.getsize(path)
        with open(path, "r+b") as handle:
            handle.write(b"\0" * size)
        os.unlink(path)


def command_names(_args) -> None:
    config = decrypt()
    for group in ("destinos", "tuneles"):
        for target in config.get(group, []):
            method = target.get("metodo") or ("ssh" if target.get("ssh") else "direct")
            print(f"{group}: {target.get('nombre')} ({target.get('motor')}, {method})")


def _filtered(config: dict, only: str | None) -> dict:
    if not only:
        return config
    text = only.lower()
    return {
        group: [t for t in config.get(group, []) if text in str(t.get("nombre", "")).lower()]
        for group in ("destinos", "tuneles")
    }


def _adb(device: str, *args: str, data: bytes | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(["adb", "-s", device, *args], input=data, capture_output=True)


def _install_debug_app(device: str) -> None:
    """Instala un APK de depuración sin destinos; run-as necesita la app instalada."""
    subprocess.run(["flutter", "build", "apk", "--debug"], cwd=ROOT, check=True)
    apk = ROOT / "build/app/outputs/flutter-apk/app-debug.apk"
    result = _adb(device, "install", "-r", str(apk))
    if result.returncode != 0:
        sys.exit(f"No se pudo instalar el APK: {result.stderr.decode().strip()}")


def command_run(args) -> None:
    config = _filtered(decrypt(), args.solo)
    if not any(config.get(group) for group in ("destinos", "tuneles")):
        sys.exit("Ningún destino coincide con el filtro.")
    if not _adb(args.device, "shell", "pm", "path", APP).stdout.strip():
        _install_debug_app(args.device)
    payload = json.dumps(config, ensure_ascii=False).encode()
    pushed = _adb(
        args.device,
        "exec-in",
        f"run-as {APP} sh -c 'mkdir -p files && umask 077 && cat > {DEVICE_FILE}'",
        data=payload,
    )
    if pushed.returncode != 0:
        sys.exit(f"No se pudo entregar la configuración con run-as: {pushed.stderr.decode().strip()}")
    try:
        command = [
            "flutter", "test", "integration_test/conexion_real_test.dart",
            "-d", args.device, *args.flutter,
        ]
        code = subprocess.run(command, cwd=ROOT).returncode
    finally:
        # La prueba lo borra al leerlo; esto cubre fallos de compilación o instalación.
        _adb(args.device, "shell", "run-as", APP, "rm", "-f", DEVICE_FILE)
    # `flutter test` desinstala la app al terminar; se deja instalada la versión normal.
    if not args.sin_reinstalar:
        _install_debug_app(args.device)
    sys.exit(code)


def main() -> None:
    parser = argparse.ArgumentParser(description="Destinos cifrados para pruebas en dispositivo.")
    sub = parser.add_subparsers(dest="command", required=True)
    sub.add_parser("guardar", help="cifra el JSON recibido por stdin").set_defaults(func=command_save)
    sub.add_parser("editar", help="edita los destinos en un tmpfs privado").set_defaults(func=command_edit)
    sub.add_parser("nombres", help="lista destinos sin mostrar secretos").set_defaults(func=command_names)
    run = sub.add_parser("ejecutar", help="entrega los destinos a la app y ejecuta la prueba")
    run.add_argument("-d", "--device", required=True, help="identificador de adb")
    run.add_argument("--solo", help="ejecuta solo destinos cuyo nombre contenga este texto")
    run.add_argument("--sin-reinstalar", action="store_true",
                     help="no reinstala la app normal tras la prueba")
    run.add_argument("flutter", nargs=argparse.REMAINDER, help="argumentos adicionales tras «--»")
    run.set_defaults(func=command_run)
    args = parser.parse_args()
    if getattr(args, "flutter", None) and args.flutter[:1] == ["--"]:
        args.flutter = args.flutter[1:]
    args.func(args)


if __name__ == "__main__":
    main()
