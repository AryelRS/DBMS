#!/usr/bin/env python3
"""Identifica y crea versiones de DBMS.

Reglas (detalle en docs/TECNICA.md, «Versionado»):
- La única fuente es `version: X.Y.Z+N` de pubspec.yaml. Gradle la usa como
  versionName/versionCode; N (versionCode) crece en cada versión.
- Versionado semántico a partir de los commits convencionales desde la última
  etiqueta `vX.Y.Z`: `feat` sube la menor, `fix` y el resto la de parche, y un
  cambio incompatible (`!` o «BREAKING CHANGE») la mayor. Antes de 1.0.0, un
  cambio incompatible sube la menor.
- Crear una versión actualiza pubspec.yaml y CHANGELOG.md, confirma
  `chore: versión X.Y.Z` y crea la etiqueta anotada local `vX.Y.Z`. No publica
  nada: `git push` queda a decisión del usuario.
- Las compilaciones de depuración añaden `-dev+<commit>` al versionName.

Uso:
  scripts/version.py actual [-d <id-adb>]
  scripts/version.py crear [auto|mayor|menor|parche] [--simular] [--trailer TEXTO]
"""
import argparse
import datetime
import json
import re
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PUBSPEC = ROOT / "pubspec.yaml"
CHANGELOG = ROOT / "CHANGELOG.md"
APP = "dev.aryel.dbms"
VERSION_LINE = re.compile(r"^version:\s*(\d+)\.(\d+)\.(\d+)\+(\d+)\s*$", re.MULTILINE)
COMMIT = re.compile(r"^(?P<type>[a-z]+)(?:\((?P<scope>[^)]*)\))?(?P<breaking>!)?:\s*(?P<subject>.+)$")
SECTIONS = [
    ("feat", "Novedades"),
    ("fix", "Correcciones"),
    ("perf", "Rendimiento"),
    ("refactor", "Reorganización"),
    ("docs", "Documentación"),
    ("test", "Pruebas"),
    ("mantenimiento", "Mantenimiento"),
    ("otros", "Otros cambios"),
]
MAINTENANCE = {"build", "ci", "chore", "style"}
LEVELS = {"parche": 0, "menor": 1, "mayor": 2}
HEADER = (
    "# Registro de cambios\n\n"
    "Versiones de DBMS según [versionado semántico](https://semver.org/lang/es/). "
    "Se genera con `scripts/version.py crear` a partir de los commits; "
    "el número entre paréntesis es el `versionCode` de Android.\n"
)


def git(*args: str, check: bool = True) -> str:
    result = subprocess.run(["git", *args], cwd=ROOT, capture_output=True, text=True)
    if check and result.returncode != 0:
        sys.exit(f"git {args[0]} falló: {result.stderr.strip()}")
    return result.stdout.strip()


def read_version() -> tuple[int, int, int, int]:
    match = VERSION_LINE.search(PUBSPEC.read_text(encoding="utf-8"))
    if not match:
        sys.exit("pubspec.yaml no tiene una línea «version: X.Y.Z+N».")
    return tuple(int(part) for part in match.groups())  # type: ignore[return-value]


def text(version: tuple[int, ...]) -> str:
    return f"{version[0]}.{version[1]}.{version[2]}"


def last_tag() -> str | None:
    tag = git("describe", "--tags", "--abbrev=0", "--match", "v[0-9]*", check=False)
    return tag or None


def commits_since(tag: str | None) -> list[dict]:
    """Commits de la rama actual desde la etiqueta, sin los de versión."""
    span = f"{tag}..HEAD" if tag else "HEAD"
    raw = git("log", "--reverse", "--format=%h%x1f%s%x1f%b%x1e", span)
    commits = []
    for record in filter(None, (item.strip() for item in raw.split("\x1e"))):
        short, subject, body = (record.split("\x1f") + ["", ""])[:3]
        match = COMMIT.match(subject)
        kind = match["type"] if match else "otros"
        if kind == "chore" and match and match["subject"].startswith("versión "):
            continue
        commits.append({
            "hash": short,
            "type": kind,
            "subject": match["subject"] if match else subject,
            "breaking": bool(match and match["breaking"]) or "BREAKING CHANGE" in body,
        })
    return commits


def suggested_level(commits: list[dict], major: int) -> str | None:
    if not commits:
        return None
    if any(commit["breaking"] for commit in commits):
        return "mayor" if major >= 1 else "menor"
    if any(commit["type"] == "feat" for commit in commits):
        return "menor"
    return "parche"


def bump(version: tuple[int, int, int, int], level: str) -> tuple[int, int, int, int]:
    major, minor, patch, build = version
    if level == "mayor":
        return major + 1, 0, 0, build + 1
    if level == "menor":
        return major, minor + 1, 0, build + 1
    return major, minor, patch + 1, build + 1


def section_of(commit: dict) -> str:
    kind = commit["type"]
    if kind in MAINTENANCE:
        return "mantenimiento"
    return kind if kind in dict(SECTIONS) else "otros"


def changelog_section(version: tuple[int, int, int, int], commits: list[dict]) -> str:
    today = datetime.date.today().isoformat()
    lines = [f"## [{text(version)}] - {today} ({version[3]})", ""]
    for key, title in SECTIONS:
        entries = [commit for commit in commits if section_of(commit) == key]
        if not entries:
            continue
        lines += [f"### {title}", ""]
        for commit in entries:
            mark = " **(incompatible)**" if commit["breaking"] else ""
            lines.append(f"- {commit['subject']}{mark} (`{commit['hash']}`)")
        lines.append("")
    return "\n".join(lines)


def _adb_version(device: str) -> str:
    result = subprocess.run(["adb", "-s", device, "shell", "dumpsys", "package", APP],
                            capture_output=True, text=True)
    name = re.search(r"versionName=(\S+)", result.stdout)
    code = re.search(r"versionCode=(\d+)", result.stdout)
    if not name or not code:
        return "no instalada"
    return f"{name[1]} ({code[1]})"


def _built_apks() -> list[str]:
    found = []
    for variant in ("debug", "release"):
        metadata = ROOT / f"build/app/outputs/apk/{variant}/output-metadata.json"
        if metadata.exists():
            element = json.loads(metadata.read_text())["elements"][0]
            found.append(f"{variant}: {element['versionName']} ({element['versionCode']})")
    return found


def command_current(args) -> None:
    version = read_version()
    tag = last_tag()
    commits = commits_since(tag)
    head = git("rev-parse", "--short=8", "HEAD")
    dirty = bool(git("status", "--porcelain", "--untracked-files=no"))
    print(f"pubspec.yaml:       {text(version)} (versionCode {version[3]})")
    print(f"Última etiqueta:    {tag or 'ninguna'}")
    print(f"Commit actual:      {head}{' con cambios sin confirmar' if dirty else ''}")
    print(f"Depuración:         {text(version)}-dev+{head}{'.cambios' if dirty else ''} ({version[3]})")
    if tag and tag != f"v{text(version)}":
        print(f"Aviso: la etiqueta {tag} no coincide con pubspec.yaml ({text(version)}).")
    level = suggested_level(commits, version[0])
    if level:
        print(f"Pendiente:          {len(commits)} commits desde {tag or 'el inicio'}; "
              f"siguiente sugerida {text(bump(version, level))} ({level})")
    else:
        print("Pendiente:          sin commits desde la última versión")
    for line in _built_apks():
        print(f"APK compilado:      {line}")
    if args.device:
        print(f"Instalada en {args.device}: {_adb_version(args.device)}")


def command_create(args) -> None:
    version = read_version()
    tag = last_tag()
    commits = commits_since(tag)
    level = suggested_level(commits, version[0]) if args.nivel == "auto" else args.nivel
    if not commits:
        sys.exit(f"No hay commits desde {tag}: no hace falta una versión nueva.")
    if args.nivel != "auto":
        suggested = suggested_level(commits, version[0])
        if suggested and LEVELS[args.nivel] < LEVELS[suggested]:
            print(f"Aviso: los commits sugieren «{suggested}» y se pidió «{args.nivel}».")
    new = bump(version, level)
    new_tag = f"v{text(new)}"
    section = changelog_section(new, commits)
    print(f"{text(version)}+{version[3]} → {text(new)}+{new[3]} ({level}), etiqueta {new_tag}\n")
    print(section)
    if args.simular:
        return
    if git("status", "--porcelain", "--untracked-files=no"):
        sys.exit("Hay cambios sin confirmar: confírmalos antes de crear la versión.")
    if git("tag", "-l", new_tag):
        sys.exit(f"La etiqueta {new_tag} ya existe.")
    pubspec = PUBSPEC.read_text(encoding="utf-8")
    PUBSPEC.write_text(
        VERSION_LINE.sub(f"version: {text(new)}+{new[3]}", pubspec, count=1), encoding="utf-8")
    previous = CHANGELOG.read_text(encoding="utf-8") if CHANGELOG.exists() else HEADER
    body = previous[len(HEADER):] if previous.startswith(HEADER) else "\n" + previous
    CHANGELOG.write_text(f"{HEADER}\n{section}{body}", encoding="utf-8")
    git("add", str(PUBSPEC), str(CHANGELOG))
    message = [f"chore: versión {text(new)}", "", f"versionCode {new[3]}."]
    trailers = [arg for trailer in args.trailer for arg in ("--trailer", trailer)]
    git("commit", "-q", "-m", "\n".join(message), *trailers)
    git("tag", "-a", new_tag, "-m", f"DBMS {text(new)} (versionCode {new[3]})")
    print(f"Creada {new_tag} en {git('rev-parse', '--short=8', 'HEAD')}. No se publicó nada (sin git push).")


def main() -> None:
    parser = argparse.ArgumentParser(description="Versiones de DBMS.")
    commands = parser.add_subparsers(dest="command", required=True)
    current = commands.add_parser("actual", help="muestra la versión y lo pendiente")
    current.add_argument("-d", "--device", help="identificador de adb para ver la versión instalada")
    current.set_defaults(func=command_current)
    create = commands.add_parser("crear", help="sube la versión, actualiza el registro y etiqueta")
    create.add_argument("nivel", nargs="?", default="auto", choices=["auto", *LEVELS])
    create.add_argument("--simular", action="store_true", help="muestra el resultado sin cambiar nada")
    create.add_argument("--trailer", action="append", default=[], help="línea final del commit (repetible)")
    create.set_defaults(func=command_create)
    args = parser.parse_args()
    args.func(args)


if __name__ == "__main__":
    main()
