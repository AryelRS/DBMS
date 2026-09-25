/// Opciones de conexión que los controladores Android implementan realmente.
class SslModeOption {
  const SslModeOption(this.value, this.label, this.description);
  final String value;
  final String label;
  final String description;
}

const _disable = SslModeOption(
  'disable',
  'Desactivado',
  'Sin cifrado. Úsalo solo en redes de confianza, en LAN o dentro de un túnel SSH.',
);

/// Con túnel SSH el tramo hasta el salto va cifrado aunque la base no use TLS.
const sshWithoutTls =
    'Sin TLS de extremo a extremo: SSH cifra el tramo hasta el servidor SSH; desde allí hasta la base viaja sin cifrar. Suficiente si la base está en el propio servidor SSH o en su red privada.';
const _require = SslModeOption(
  'require',
  'require: cifrar sin verificar',
  'Exige TLS pero no verifica el certificado: no protege contra suplantación.',
);
const _verifyCa = SslModeOption(
  'verify-ca',
  'verify-ca: verificar autoridad',
  'Exige TLS y un certificado emitido por una autoridad en la que confía Android.',
);
const _verifyFull = SslModeOption(
  'verify-full',
  'verify-full: verificar certificado y nombre',
  'Exige TLS, autoridad de confianza y que el nombre del servidor coincida. Recomendado.',
);

/// pgJDBC admite los cinco modos de libpq que se muestran.
const postgresSslModes = [
  _disable,
  SslModeOption(
    'prefer',
    'prefer: TLS si está disponible',
    'Intenta TLS y continúa sin cifrado si el servidor no lo admite. No verifica identidad.',
  ),
  _require,
  _verifyCa,
  _verifyFull,
];

/// MariaDB Connector/J 3.x no tiene modo «prefer».
const mysqlSslModes = [_disable, _require, _verifyCa, _verifyFull];

/// Modos por motor; `null` conserva el interruptor TLS de los demás motores.
List<SslModeOption>? sslModesFor(String dbType) => switch (dbType) {
  'postgres' => postgresSslModes,
  'mysql' => mysqlSslModes,
  _ => null,
};

/// Traduce el contrato anterior (`ssl` + `required`) al modo explícito.
String normalizedSslMode(String dbType, bool ssl, String? mode) {
  final options = sslModesFor(dbType);
  if (options == null) return mode ?? 'verify-full';
  if (!ssl) return 'disable';
  final value = mode == 'required' ? 'require' : mode;
  return options.any((option) => option.value == value)
      ? value!
      : 'verify-full';
}

const connectionModes = {
  'direct': 'Directa',
  'ssh': 'Túnel SSH',
  'proxy': 'Proxy HTTP',
};

String connectionModeOf(Map<String, dynamic>? connection) =>
    connection?['sshEnabled'] == true
    ? 'ssh'
    : connection?['proxyEnabled'] == true
    ? 'proxy'
    : 'direct';
