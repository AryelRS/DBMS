#!/usr/bin/env python3
"""Bases desechables para probar en el teléfono la manipulación de datos.

Levanta PostgreSQL 16 y MySQL 8.4 (y, opcionalmente, MariaDB 11.4 y SQL Server 2022) en
Docker, con datos en tmpfs, el usuario `dbms_app` (con permisos para ver
sesiones y bloqueos) y `dbms_lectura` (solo lectura, sin esos permisos), y
contraseñas aleatorias que solo existen en `$XDG_RUNTIME_DIR` (0600) mientras
los contenedores viven. Los puertos se publican en 127.0.0.1 del equipo y
`adb reverse` los expone como 127.0.0.1 del teléfono, sin abrirlos a la red.

La configuración se entrega igual que en `secretos_pruebas.py`: por
`adb exec-in` + `run-as` al almacenamiento privado de la app depurable, y la
prueba `integration_test/datos_real_test.dart` la borra al leerla.

Al terminar `ejecutar` (salvo con `--sin-reinstalar`) se reinstala el APK de
depuración con las conexiones «Pruebas PostgreSQL» y «Pruebas MySQL» ya
guardadas y `adb reverse` activo, listas para probar a mano. La app las importa
al arrancar (solo si es depurable), borra el archivo y cifra las contraseñas con
Android Keystore; si ya existen con ese nombre, las actualiza.

Uso:
  scripts/pruebas_datos.py iniciar [--mariadb] [--sqlserver] [--ssh]  # crea contenedores y datos
  scripts/pruebas_datos.py ejecutar -d <id> [--sin-reinstalar] [-- args de flutter test]
  scripts/pruebas_datos.py precargar -d <id> [--reinstalar]  # solo instala y precarga
  scripts/pruebas_datos.py sql pg|mysql|maria|mssql # consola en el contenedor
  scripts/pruebas_datos.py detener                 # elimina contenedores, estado y adb reverse
"""
import argparse
import json
import os
import secrets
import subprocess
import sys
import time
from pathlib import Path

APP = "dev.aryel.dbms"
DEVICE_FILE = "files/prueba_datos.json"
SEED_FILE = "files/conexiones_precargadas.json"
SEED_NAMES = {"pg": "Pruebas PostgreSQL", "mysql": "Pruebas MySQL", "maria": "Pruebas MariaDB",
              "mssql": "Pruebas SQL Server"}
ENGINE_TYPES = {"pg": "postgres", "mysql": "mysql", "maria": "mysql", "mssql": "sqlserver"}
ROOT = Path(__file__).resolve().parent.parent
RUNTIME = Path(os.environ.get("XDG_RUNTIME_DIR", "/tmp"))
STATE = RUNTIME / "dbms-pruebas-datos.json"
PG = {"name": "dbms-prueba-pg", "image": "postgres:16", "port": 55432}
MYSQL = {"name": "dbms-prueba-mysql", "image": "mysql:8.4", "port": 53307}
MARIA = {"name": "dbms-prueba-maria", "image": "mariadb:11.4", "port": 53306}
MSSQL = {"name": "dbms-prueba-mssql", "image": "mcr.microsoft.com/mssql/server:2022-latest", "port": 51433}
SSH = {"name": "dbms-prueba-ssh", "image": "alpine:3.20", "port": 52222}
# Servidor SSH mínimo: acepta contraseña y reenvío TCP, como un salto real.
# Alpine trae «AllowTcpForwarding no» y sshd usa la primera aparición de cada
# opción: se imponen con -o, que prevalece sobre el archivo.
SSHD_SCRIPT = (
    "apk add --no-cache openssh >/dev/null && ssh-keygen -A >/dev/null"
    " && echo \"root:$SSH_PASSWORD\" | chpasswd"
    " && exec /usr/sbin/sshd -D -e -o PermitRootLogin=yes -o PasswordAuthentication=yes"
    " -o AllowTcpForwarding=yes"
)
SQLCMD = "/opt/mssql-tools18/bin/sqlcmd"

PG_SEED = """
CREATE SCHEMA ventas;
CREATE TABLE ventas.clientes (
  id bigserial PRIMARY KEY,
  nombre text NOT NULL,
  email varchar(120) UNIQUE,
  activo boolean NOT NULL DEFAULT true,
  saldo numeric(12,2) DEFAULT 0,
  alta date DEFAULT DATE '2026-01-01',
  ficha jsonb,
  codigo uuid,
  nota text
);
COMMENT ON TABLE ventas.clientes IS 'Clientes de prueba';
INSERT INTO ventas.clientes (nombre, email, activo, saldo, alta, ficha, codigo, nota)
SELECT 'Cliente ' || lpad(n::text, 3, '0'), 'c' || n || '@ejemplo.test', n % 3 <> 0,
       n * 10.5, DATE '2026-01-01' + n, jsonb_build_object('n', n),
       ('00000000-0000-0000-0000-' || lpad(n::text, 12, '0'))::uuid,
       CASE WHEN n % 5 = 0 THEN NULL WHEN n = 7 THEN '100%_seguro' ELSE 'nota ' || n END
FROM generate_series(1, 60) AS n;
CREATE TABLE ventas.pedidos (
  id serial PRIMARY KEY,
  cliente_id bigint NOT NULL REFERENCES ventas.clientes(id),
  total numeric(10,2) NOT NULL,
  creado timestamp NOT NULL DEFAULT TIMESTAMP '2026-02-01 10:00:00'
);
CREATE INDEX pedidos_cliente_idx ON ventas.pedidos (cliente_id);
INSERT INTO ventas.pedidos (cliente_id, total) SELECT n, n * 3 FROM generate_series(1, 10) AS n;
CREATE TABLE ventas.lineas (
  pedido_id int REFERENCES ventas.pedidos(id) ON DELETE CASCADE,
  linea int,
  producto text NOT NULL,
  PRIMARY KEY (pedido_id, linea)
);
INSERT INTO ventas.lineas VALUES (1, 1, 'Lápiz'), (1, 2, 'Goma'), (2, 1, 'Cuaderno');
CREATE TABLE ventas.registro (momento timestamp, texto text);
INSERT INTO ventas.registro VALUES (TIMESTAMP '2026-03-01 00:00:00', 'sin clave primaria');
CREATE TABLE ventas."Productos Especiales" ("Código" text PRIMARY KEY, "Precio Unitario" numeric(8,2));
INSERT INTO ventas."Productos Especiales" VALUES ('A"1', 1.50), ('B;2', 2.25);
CREATE VIEW ventas.clientes_activos AS SELECT id, nombre FROM ventas.clientes WHERE activo;
CREATE TABLE public.notas (id int PRIMARY KEY, texto text);
INSERT INTO public.notas VALUES (1, 'esquema public');
"""

# Mismos objetos en SQL Server 2022; «dbo» hace el papel de «public». El
# código con corchete prueba la delimitación [ ] del motor.
MSSQL_SEED = """
CREATE SCHEMA ventas;
GO
CREATE TABLE ventas.clientes (
  id bigint IDENTITY(1,1) PRIMARY KEY,
  nombre nvarchar(80) NOT NULL,
  email nvarchar(120) UNIQUE,
  activo bit NOT NULL DEFAULT 1,
  saldo decimal(12,2) DEFAULT 0,
  alta date DEFAULT '2026-01-01',
  ficha nvarchar(max),
  nota nvarchar(max)
);
WITH s(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM s WHERE n < 60)
INSERT INTO ventas.clientes (nombre, email, activo, saldo, alta, ficha, nota)
SELECT CONCAT(N'Cliente ', RIGHT('000' + CAST(n AS varchar(3)), 3)), CONCAT('c', n, '@ejemplo.test'),
       CASE WHEN n % 3 <> 0 THEN 1 ELSE 0 END, n * 10.5, DATEADD(day, n, '2026-01-01'),
       CONCAT('{"n": ', n, '}'),
       CASE WHEN n % 5 = 0 THEN NULL WHEN n = 7 THEN N'100%_seguro' ELSE CONCAT(N'nota ', n) END
FROM s;
CREATE TABLE ventas.pedidos (
  id int IDENTITY(1,1) PRIMARY KEY,
  cliente_id bigint NOT NULL CONSTRAINT pedidos_cliente_fk REFERENCES ventas.clientes(id),
  total decimal(10,2) NOT NULL,
  creado datetime2 NOT NULL DEFAULT '2026-02-01T10:00:00'
);
CREATE INDEX pedidos_cliente_idx ON ventas.pedidos (cliente_id);
WITH s(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM s WHERE n < 10)
INSERT INTO ventas.pedidos (cliente_id, total) SELECT n, n * 3 FROM s;
CREATE TABLE ventas.lineas (
  pedido_id int NOT NULL CONSTRAINT lineas_pedido_fk REFERENCES ventas.pedidos(id) ON DELETE CASCADE,
  linea int NOT NULL,
  producto nvarchar(80) NOT NULL,
  PRIMARY KEY (pedido_id, linea)
);
INSERT INTO ventas.lineas VALUES (1, 1, N'Lápiz'), (1, 2, N'Goma'), (2, 1, N'Cuaderno');
CREATE TABLE ventas.registro (momento datetime2, texto nvarchar(max));
INSERT INTO ventas.registro VALUES ('2026-03-01T00:00:00', N'sin clave primaria');
CREATE TABLE ventas.[Productos Especiales] ([Código] nvarchar(20) PRIMARY KEY, [Precio Unitario] decimal(8,2));
INSERT INTO ventas.[Productos Especiales] VALUES (N'A]1', 1.50), (N'B;2', 2.25);
GO
CREATE VIEW ventas.clientes_activos AS SELECT id, nombre FROM ventas.clientes WHERE activo = 1;
GO
CREATE TABLE dbo.notas (id int PRIMARY KEY, texto nvarchar(max));
INSERT INTO dbo.notas VALUES (1, N'esquema dbo');
GO
"""

# Válido en MySQL 8.4 y MariaDB 11.4.
MYSQL_SEED = """
CREATE TABLE clientes (
  id bigint AUTO_INCREMENT PRIMARY KEY,
  nombre varchar(80) NOT NULL,
  email varchar(120) UNIQUE,
  activo boolean NOT NULL DEFAULT true,
  saldo decimal(12,2) DEFAULT 0,
  alta date DEFAULT '2026-01-01',
  ficha json,
  nota text
) COMMENT='Clientes de prueba';
INSERT INTO clientes (nombre, email, activo, saldo, alta, ficha, nota)
WITH RECURSIVE s(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM s WHERE n < 60)
SELECT CONCAT('Cliente ', LPAD(n, 3, '0')), CONCAT('c', n, '@ejemplo.test'), n % 3 <> 0,
       n * 10.5, DATE_ADD('2026-01-01', INTERVAL n DAY), JSON_OBJECT('n', n),
       CASE WHEN n % 5 = 0 THEN NULL WHEN n = 7 THEN '100%_seguro' ELSE CONCAT('nota ', n) END
FROM s;
CREATE TABLE pedidos (
  id int AUTO_INCREMENT PRIMARY KEY,
  cliente_id bigint NOT NULL,
  total decimal(10,2) NOT NULL,
  creado datetime NOT NULL DEFAULT '2026-02-01 10:00:00',
  CONSTRAINT pedidos_cliente_fk FOREIGN KEY (cliente_id) REFERENCES clientes(id)
);
INSERT INTO pedidos (cliente_id, total)
WITH RECURSIVE s(n) AS (SELECT 1 UNION ALL SELECT n + 1 FROM s WHERE n < 10) SELECT n, n * 3 FROM s;
CREATE TABLE lineas (
  pedido_id int, linea int, producto varchar(80) NOT NULL,
  PRIMARY KEY (pedido_id, linea),
  CONSTRAINT lineas_pedido_fk FOREIGN KEY (pedido_id) REFERENCES pedidos(id) ON DELETE CASCADE
);
INSERT INTO lineas VALUES (1, 1, 'Lápiz'), (1, 2, 'Goma'), (2, 1, 'Cuaderno');
CREATE TABLE registro (momento datetime, texto text);
INSERT INTO registro VALUES ('2026-03-01 00:00:00', 'sin clave primaria');
CREATE TABLE `Productos Especiales` (`Código` varchar(20) PRIMARY KEY, `Precio Unitario` decimal(8,2));
INSERT INTO `Productos Especiales` VALUES ('A`1', 1.50), ('B;2', 2.25);
CREATE VIEW clientes_activos AS SELECT id, nombre FROM clientes WHERE activo;
"""


def _run(*command: str, data: bytes | None = None, check: bool = True) -> subprocess.CompletedProcess:
    result = subprocess.run(command, input=data, capture_output=True)
    if check and result.returncode != 0:
        # Nunca se imprime la orden: puede llevar contraseñas en el entorno.
        sys.exit(f"Falló {command[0]} {command[1]}: {result.stderr.decode(errors='replace').strip()[-800:]}")
    return result


LIMITED_USER = "dbms_lectura"
PG_LIMITED_GRANTS = f"""
GRANT USAGE ON SCHEMA ventas, public TO {LIMITED_USER};
GRANT SELECT ON ALL TABLES IN SCHEMA ventas, public TO {LIMITED_USER};
"""


def _grant(container: str, client: str, root_env: str, limited_password: str, extra: str) -> None:
    """Privilegios de monitorización para dbms_app y un usuario que solo lee.

    Se ejecuta como root con la contraseña que el propio contenedor guarda en su
    entorno: no sale del contenedor. El SQL, con la contraseña del usuario de
    lectura, viaja por la entrada estándar y no aparece en la lista de procesos.
    """
    sql = (extra
           + f"CREATE USER '{LIMITED_USER}'@'%' IDENTIFIED BY '{limited_password}';\n"
           + f"GRANT SELECT ON dbms_datos.* TO '{LIMITED_USER}'@'%';\n")
    _run("docker", "exec", "-i", container, "sh", "-c",
         f'MYSQL_PWD="${root_env}" exec {client} -u root', data=sql.encode())


def _sqlcmd(database: str, script: str) -> None:
    """Ejecuta T-SQL como sa; la contraseña se toma del entorno del contenedor."""
    _run("docker", "exec", "-i", MSSQL["name"], "sh", "-c",
         f'SQLCMDPASSWORD="$MSSQL_SA_PASSWORD" exec {SQLCMD} -C -b -S localhost -U sa -d {database} -i /dev/stdin',
         data=script.encode())


def _start_sqlserver(credentials: dict) -> None:
    # SQL Server exige 2 GB y una contraseña de sa compleja; la de sa no sale del contenedor.
    _run(
        "docker", "run", "-d", "--rm", "--name", MSSQL["name"], "--memory", "2g",
        "-p", f"127.0.0.1:{MSSQL['port']}:1433", "-e", "ACCEPT_EULA=Y", "-e", "MSSQL_PID=Developer",
        "-e", f"MSSQL_SA_PASSWORD={secrets.token_urlsafe(18)}Aa1!", MSSQL["image"],
    )
    ready = ["docker", "exec", MSSQL["name"], "sh", "-c",
             f'SQLCMDPASSWORD="$MSSQL_SA_PASSWORD" {SQLCMD} -C -S localhost -U sa -Q "SELECT 1"']
    _wait(ready, "SQL Server")
    # dbms_app administra la base y puede ver y terminar sesiones; dbms_lectura solo lee.
    _sqlcmd("master", f"""
CREATE DATABASE dbms_datos;
GO
CREATE LOGIN dbms_app WITH PASSWORD = '{credentials["password"]}', CHECK_POLICY = OFF;
CREATE LOGIN {LIMITED_USER} WITH PASSWORD = '{credentials["limited"]}', CHECK_POLICY = OFF;
GRANT VIEW SERVER STATE TO dbms_app;
GRANT ALTER ANY CONNECTION TO dbms_app;
GO
""")
    _sqlcmd("dbms_datos", f"""
CREATE USER dbms_app FOR LOGIN dbms_app;
ALTER ROLE db_owner ADD MEMBER dbms_app;
CREATE USER {LIMITED_USER} FOR LOGIN {LIMITED_USER};
ALTER ROLE db_datareader ADD MEMBER {LIMITED_USER};
GO
""" + MSSQL_SEED)


def _start_ssh(state: dict) -> None:
    """Salto SSH desechable hacia el contenedor de PostgreSQL, por su IP en la red de Docker.

    Guarda en el estado las huellas SHA256 de sus claves de servidor, calculadas en el
    propio contenedor: la prueba comprueba que la app muestra una de ellas.
    """
    _run("docker", "run", "-d", "--rm", "--name", SSH["name"], "--memory", "64m",
         "-p", f"127.0.0.1:{SSH['port']}:22", "-e", f"SSH_PASSWORD={state['ssh']['password']}",
         SSH["image"], "sh", "-c", SSHD_SCRIPT)
    _wait(["docker", "exec", SSH["name"], "sh", "-c", "pgrep sshd && nc -z 127.0.0.1 22"], "SSH")
    listed = _run("docker", "exec", SSH["name"], "sh", "-c",
                  "for key in /etc/ssh/ssh_host_*_key.pub; do ssh-keygen -lf $key; done")
    state["ssh"]["fingerprints"] = [line.split()[1] for line in listed.stdout.decode().splitlines() if line]
    target = _run("docker", "inspect", "-f", "{{range .NetworkSettings.Networks}}{{.IPAddress}}{{end}}", PG["name"])
    state["ssh"]["pg_host"] = target.stdout.decode().strip()


def _engine_states(state: dict) -> dict:
    """Solo las bases de datos; el salto SSH no es una conexión que precargar."""
    return {motor: value for motor, value in state.items() if motor in SEED_NAMES}


def _write_state(state: dict) -> None:
    fd = os.open(STATE, os.O_WRONLY | os.O_CREAT | os.O_TRUNC, 0o600)
    with os.fdopen(fd, "w") as handle:
        json.dump(state, handle)


def _load_state() -> dict:
    if not STATE.exists():
        sys.exit("No hay bases de prueba activas. Ejecuta primero «iniciar».")
    return json.loads(STATE.read_text())


def _wait(check: list[str], label: str) -> None:
    for _ in range(90):
        if subprocess.run(check, capture_output=True).returncode == 0:
            return
        time.sleep(1)
    sys.exit(f"{label} no quedó lista en 90 s.")


def command_start(args) -> None:
    command_stop(None, quiet=True)
    def credentials(port: int) -> dict:
        return {"password": secrets.token_urlsafe(18), "limited": secrets.token_urlsafe(18), "port": port}

    state = {"pg": credentials(PG["port"]), "mysql": credentials(MYSQL["port"])}
    if args.mariadb:
        state["maria"] = credentials(MARIA["port"])
    if args.sqlserver:
        state["mssql"] = credentials(MSSQL["port"])
    if args.ssh:
        state["ssh"] = {"password": secrets.token_urlsafe(18), "port": SSH["port"]}
    _write_state(state)
    _run(
        "docker", "run", "-d", "--rm", "--name", PG["name"], "--memory", "384m",
        "--tmpfs", "/var/lib/postgresql/data", "-p", f"127.0.0.1:{PG['port']}:5432",
        "-e", "POSTGRES_USER=dbms_app", "-e", "POSTGRES_DB=dbms_datos",
        "-e", f"POSTGRES_PASSWORD={state['pg']['password']}", PG["image"],
    )
    _run(
        "docker", "run", "-d", "--rm", "--name", MYSQL["name"], "--memory", "1g",
        "--tmpfs", "/var/lib/mysql", "-p", f"127.0.0.1:{MYSQL['port']}:3306",
        "-e", f"MYSQL_ROOT_PASSWORD={secrets.token_urlsafe(18)}",
        "-e", "MYSQL_DATABASE=dbms_datos", "-e", "MYSQL_USER=dbms_app",
        "-e", f"MYSQL_PASSWORD={state['mysql']['password']}", MYSQL["image"],
        # performance_schema activo, como en un servidor real: sin él no se ven bloqueos.
        "--innodb-buffer-pool-size=64M",
        "--character-set-server=utf8mb4", "--collation-server=utf8mb4_0900_ai_ci",
    )
    if args.mariadb:
        _run(
            "docker", "run", "-d", "--rm", "--name", MARIA["name"], "--memory", "512m",
            "--tmpfs", "/var/lib/mysql", "-p", f"127.0.0.1:{MARIA['port']}:3306",
            "-e", f"MARIADB_ROOT_PASSWORD={secrets.token_urlsafe(18)}",
            "-e", "MARIADB_DATABASE=dbms_datos", "-e", "MARIADB_USER=dbms_app",
            "-e", f"MARIADB_PASSWORD={state['maria']['password']}", MARIA["image"],
            "--innodb-buffer-pool-size=64M", "--character-set-server=utf8mb4",
            "--collation-server=utf8mb4_unicode_ci",
        )
    _wait(["docker", "exec", PG["name"], "pg_isready", "-U", "dbms_app", "-d", "dbms_datos", "-h", "127.0.0.1"], "PostgreSQL")
    # El script de arranque de la imagen reinicia el servidor; se espera a la conexión TCP estable.
    time.sleep(2)
    _wait(["docker", "exec", PG["name"], "pg_isready", "-U", "dbms_app", "-d", "dbms_datos", "-h", "127.0.0.1"], "PostgreSQL")
    _run("docker", "exec", "-i", PG["name"], "psql", "-v", "ON_ERROR_STOP=1", "-q",
         "-U", "dbms_app", "-d", "dbms_datos", data=PG_SEED.encode())
    # dbms_app es superusuario; dbms_lectura solo lee, para probar la falta de permisos.
    _run("docker", "exec", "-i", PG["name"], "psql", "-v", "ON_ERROR_STOP=1", "-q",
         "-U", "dbms_app", "-d", "dbms_datos",
         data=(f"CREATE ROLE {LIMITED_USER} LOGIN PASSWORD '{state['pg']['limited']}';\n"
               + PG_LIMITED_GRANTS).encode())
    # La imagen de MySQL arranca un servidor temporal sin red antes del definitivo:
    # se espera a que el usuario de la aplicación pueda consultar por TCP.
    mysql_ready = ["docker", "exec", "-e", f"MYSQL_PWD={state['mysql']['password']}", MYSQL["name"],
                   "mysql", "-h", "127.0.0.1", "-u", "dbms_app", "dbms_datos", "-e", "SELECT 1"]
    _wait(mysql_ready, "MySQL")
    # Sin locale, el cliente de la imagen usaría latin1 y codificaría dos veces «Código».
    _run("docker", "exec", "-i", "-e", f"MYSQL_PWD={state['mysql']['password']}", MYSQL["name"],
         "mysql", "--default-character-set=utf8mb4", "-h", "127.0.0.1", "-u", "dbms_app", "dbms_datos",
         data=MYSQL_SEED.encode())
    _grant(MYSQL["name"], "mysql", "MYSQL_ROOT_PASSWORD", state["mysql"]["limited"],
           "GRANT PROCESS ON *.* TO 'dbms_app'@'%';\n"
           "GRANT SELECT ON performance_schema.* TO 'dbms_app'@'%';\n")
    engines = [f"PostgreSQL 16 en 127.0.0.1:{PG['port']}", f"MySQL 8.4 en 127.0.0.1:{MYSQL['port']}"]
    if args.mariadb:
        _wait(["docker", "exec", MARIA["name"], "healthcheck.sh", "--connect", "--innodb_initialized"], "MariaDB")
        _run("docker", "exec", "-i", "-e", f"MYSQL_PWD={state['maria']['password']}", MARIA["name"],
             "mariadb", "--default-character-set=utf8mb4", "-u", "dbms_app", "dbms_datos",
             data=MYSQL_SEED.encode())
        _grant(MARIA["name"], "mariadb", "MARIADB_ROOT_PASSWORD", state["maria"]["limited"],
               "GRANT PROCESS ON *.* TO 'dbms_app'@'%';\n")
        engines.append(f"MariaDB 11.4 en 127.0.0.1:{MARIA['port']}")
    if args.sqlserver:
        _start_sqlserver(state["mssql"])
        engines.append(f"SQL Server 2022 en 127.0.0.1:{MSSQL['port']}")
    if args.ssh:
        _start_ssh(state)
        _write_state(state)
        engines.append(f"salto SSH en 127.0.0.1:{SSH['port']} hacia PostgreSQL")
    print(", ".join(engines) + f" (base dbms_datos, usuarios dbms_app y {LIMITED_USER}).")
    print(f"Contraseñas aleatorias en {STATE} (0600); desaparecen con «detener».")


def command_sql(args) -> None:
    state = _load_state()
    if args.motor == "pg":
        os.execvp("docker", ["docker", "exec", "-it", PG["name"], "psql", "-U", "dbms_app", "-d", "dbms_datos"])
    if args.motor not in state:
        sys.exit(f"El motor {args.motor} no está en marcha.")
    if args.motor == "mssql":
        os.execvp("docker", ["docker", "exec", "-it", "-e", f"SQLCMDPASSWORD={state['mssql']['password']}",
                             MSSQL["name"], SQLCMD, "-C", "-S", "localhost", "-U", "dbms_app", "-d", "dbms_datos"])
    spec, client = (MYSQL, "mysql") if args.motor == "mysql" else (MARIA, "mariadb")
    os.execvp("docker", ["docker", "exec", "-it", "-e", f"MYSQL_PWD={state[args.motor]['password']}",
                         spec["name"], client, "--default-character-set=utf8mb4", "-u", "dbms_app", "dbms_datos"])


def _adb(device: str, *args: str, data: bytes | None = None) -> subprocess.CompletedProcess:
    return subprocess.run(["adb", "-s", device, *args], input=data, capture_output=True)


def _install_debug_app(device: str) -> None:
    subprocess.run(["flutter", "build", "apk", "--debug"], cwd=ROOT, check=True)
    apk = ROOT / "build/app/outputs/flutter-apk/app-debug.apk"
    result = _adb(device, "install", "-r", str(apk))
    if result.returncode != 0:
        sys.exit(f"No se pudo instalar el APK: {result.stderr.decode().strip()}")


def _reverse(device: str, state: dict) -> None:
    for motor in state:
        port = str(state[motor]["port"])
        if _adb(device, "reverse", f"tcp:{port}", f"tcp:{port}").returncode != 0:
            sys.exit("No se pudo configurar adb reverse.")


def _push_private(device: str, path: str, payload: dict) -> None:
    """Escribe un JSON en el almacenamiento privado de la app (0600), sin pasar por disco."""
    pushed = _adb(
        device, "exec-in",
        f"run-as {APP} sh -c 'mkdir -p files && umask 077 && cat > {path}'",
        data=json.dumps(payload).encode(),
    )
    if pushed.returncode != 0:
        sys.exit(f"No se pudo entregar {path} con run-as: {pushed.stderr.decode().strip()}")


def _preload(device: str, state: dict) -> None:
    """Deja guardadas en la app las conexiones de las bases desechables."""
    _reverse(device, state)
    seed = {"conexiones": [
        {"name": SEED_NAMES[motor], "dbType": ENGINE_TYPES[motor],
         "note": "Base desechable de scripts/pruebas_datos.py; «precargar» la actualiza.",
         "host": "127.0.0.1", "port": value["port"], "database": "dbms_datos",
         "username": "dbms_app", "password": value["password"], "ssl": False, "sslMode": "disable",
         "connectionMode": "direct", "connectTimeoutSecs": 15, "readOnly": False, "isProduction": False}
        for motor, value in _engine_states(state).items()
    ]}
    # La app importa el archivo en su primer listado de conexiones, al arrancar.
    _adb(device, "shell", "am", "force-stop", APP)
    _push_private(device, SEED_FILE, seed)
    # `adb shell` une los argumentos con espacios; `adb logcat` los escapa por su cuenta.
    since = _adb(device, "shell", "date", "'+%m-%d %H:%M:%S.000'").stdout.decode().strip()
    _adb(device, "shell", "am", "start", "-W", "-n", f"{APP}/.MainActivity")
    for _ in range(60):
        if _adb(device, "shell", "run-as", APP, "ls", SEED_FILE).returncode != 0:
            break
        time.sleep(0.5)
    else:
        # Nunca se deja el archivo con contraseñas si la app no lo consumió.
        _adb(device, "shell", "run-as", APP, "rm", "-f", SEED_FILE)
        sys.exit("La app no importó las conexiones en 30 s; se borró el archivo de precarga.")
    time.sleep(1)
    log = _adb(device, "logcat", "-d", "-T", since, "-s", "DBMS-Precarga").stdout.decode(errors="replace").strip()
    last = log.splitlines()[-1] if log else ""
    if "precargadas" not in last:
        sys.exit(f"La app descartó la precarga: {last or 'sin registro DBMS-Precarga'}")
    names = " y ".join(f"«{SEED_NAMES[motor]}»" for motor in _engine_states(state))
    print(f"Conexiones precargadas: {names}; adb reverse activo hasta «detener» o desconectar el teléfono.")


def command_run(args) -> None:
    state = _load_state()
    config = {
        motor: {"host": "127.0.0.1", "puerto": value["port"], "base": "dbms_datos",
                "usuario": "dbms_app", "contrasena": value["password"],
                "usuario_limitado": LIMITED_USER, "contrasena_limitada": value.get("limited", "")}
        for motor, value in _engine_states(state).items()
    }
    if "ssh" in state:
        config["ssh"] = {"host": "127.0.0.1", "puerto": state["ssh"]["port"], "usuario": "root",
                         "contrasena": state["ssh"]["password"], "huellas": state["ssh"]["fingerprints"],
                         "destino_pg": state["ssh"]["pg_host"]}
    _reverse(args.device, state)
    if not _adb(args.device, "shell", "pm", "path", APP).stdout.strip():
        _install_debug_app(args.device)
    # `flutter test` instala encima y conserva los datos: la prueba «precarga:»
    # comprueba que las conexiones guardadas consultan su base.
    _preload(args.device, state)
    _push_private(args.device, DEVICE_FILE, config)
    try:
        command = ["flutter", "test", "integration_test/datos_real_test.dart", "-d", args.device, *args.flutter]
        code = subprocess.run(command, cwd=ROOT).returncode
    finally:
        _adb(args.device, "shell", "run-as", APP, "rm", "-f", DEVICE_FILE)
        if args.sin_reinstalar:
            for motor in state:
                _adb(args.device, "reverse", "--remove", f"tcp:{state[motor]['port']}")
    if not args.sin_reinstalar:
        # `flutter test` desinstala la app: se reinstala con las conexiones ya guardadas.
        _install_debug_app(args.device)
        _preload(args.device, state)
    sys.exit(code)


def command_preload(args) -> None:
    state = _load_state()
    if args.reinstalar or not _adb(args.device, "shell", "pm", "path", APP).stdout.strip():
        _install_debug_app(args.device)
    _preload(args.device, state)


def command_stop(_args, quiet: bool = False) -> None:
    for spec in (PG, MYSQL, MARIA, MSSQL, SSH):
        subprocess.run(["docker", "rm", "-f", spec["name"]], capture_output=True)
    # Solo los puertos de estas bases: otras sesiones pueden usar su propio adb reverse.
    listed = subprocess.run(["adb", "devices"], capture_output=True, text=True)
    for line in listed.stdout.splitlines()[1:]:
        if line.endswith("\tdevice"):
            for spec in (PG, MYSQL, MARIA, MSSQL, SSH):
                _adb(line.split("\t")[0], "reverse", "--remove", f"tcp:{spec['port']}")
    if STATE.exists():
        STATE.unlink()
    if not quiet:
        print("Contenedores y estado eliminados.")


def main() -> None:
    parser = argparse.ArgumentParser(description="Bases desechables para pruebas de datos en dispositivo.")
    commands = parser.add_subparsers(dest="command", required=True)
    start = commands.add_parser("iniciar")
    start.add_argument("--mariadb", action="store_true", help="añade también MariaDB 11.4")
    start.add_argument("--sqlserver", action="store_true", help="añade también SQL Server 2022 (2 GB de memoria)")
    start.add_argument("--ssh", action="store_true", help="añade un salto SSH hacia PostgreSQL")
    start.set_defaults(func=command_start)
    commands.add_parser("detener").set_defaults(func=command_stop)
    sql = commands.add_parser("sql")
    sql.add_argument("motor", choices=["pg", "mysql", "maria", "mssql"])
    sql.set_defaults(func=command_sql)
    run = commands.add_parser("ejecutar")
    run.add_argument("-d", "--device", required=True, help="identificador de adb")
    run.add_argument("--sin-reinstalar", action="store_true", help="no reinstalar la app normal al terminar")
    run.add_argument("flutter", nargs=argparse.REMAINDER, help="argumentos adicionales tras «--»")
    run.set_defaults(func=command_run)
    preload = commands.add_parser("precargar", help="instala la app de depuración con las conexiones guardadas")
    preload.add_argument("-d", "--device", required=True, help="identificador de adb")
    preload.add_argument("--reinstalar", action="store_true", help="compila e instala el APK aunque ya esté instalado")
    preload.set_defaults(func=command_preload)
    args = parser.parse_args()
    if getattr(args, "flutter", None) and args.flutter[0] == "--":
        args.flutter = args.flutter[1:]
    args.func(args)


if __name__ == "__main__":
    main()
