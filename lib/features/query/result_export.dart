import 'dart:convert';
import 'package:flutter/services.dart';
import '../../core/database_gateway.dart';

/// Exporta únicamente la página visible; JSON conserva columnas duplicadas y nulos.
String encodeResult(Json result, {required bool csv}) {
  final columns = List<String>.from(result['columns'] ?? []);
  final rows = List<List<dynamic>>.from(
    (result['rows'] as List? ?? []).map((row) => List<dynamic>.from(row)),
  );
  if (!csv) {
    return const JsonEncoder.withIndent(
      '  ',
    ).convert({'columns': columns, 'rows': rows});
  }
  String cell(dynamic value) {
    var text = value == null ? '' : '$value';
    // Impide que una hoja de cálculo interprete texto de la BD como una fórmula.
    if (value is String && RegExp(r'^[\s]*[=+@\-\t\r\n]').hasMatch(text)) {
      text = "'$text";
    }
    return '"${text.replaceAll('"', '""')}"';
  }

  return [
    columns.map(cell).join(','),
    ...rows.map((row) => row.map(cell).join(',')),
  ].join('\r\n');
}

class ResultExporter {
  const ResultExporter();
  static const _channel = MethodChannel('dev.aryel.dbms/files');
  Future<String> export(
    Json result, {
    required bool csv,
    required bool share,
  }) async {
    final content = encodeResult(result, csv: csv);
    if (utf8.encode(content).length > 4 * 1024 * 1024) {
      throw const FormatException(
        'La página supera el límite de exportación de 4 MB.',
      );
    }
    return await _channel.invokeMethod<String>(share ? 'share' : 'save', {
          'content': content,
          'fileName': 'resultados.${csv ? 'csv' : 'json'}',
          'mimeType': csv ? 'text/csv' : 'application/json',
        }) ??
        'Operación cancelada.';
  }

  /// Abre un archivo `.sql` con el selector nativo. `null` si se cancela.
  Future<Json?> openScript() async {
    try {
      final response = await _channel.invokeMethod<dynamic>('openText');
      return response == null
          ? null
          : Map<String, dynamic>.from(response as Map);
    } on MissingPluginException {
      throw const FormatException(
        'Abrir archivos requiere la aplicación Android y sus controladores nativos.',
      );
    } on PlatformException catch (error) {
      throw FormatException(error.message ?? 'No se pudo abrir el archivo.');
    }
  }

  /// Guarda o comparte [content] como `.sql` mediante el canal de archivos.
  Future<String> saveOrShareScript(String content, {required bool share}) =>
      _scriptFile(content, share: share);

  Future<String> _scriptFile(String content, {required bool share}) async {
    try {
      return await _channel.invokeMethod<String>(share ? 'share' : 'save', {
            'content': content,
            'fileName': 'script.sql',
            'mimeType': 'application/sql',
          }) ??
          'Operación cancelada.';
    } on MissingPluginException {
      throw const FormatException(
        'Guardar y compartir requieren la aplicación Android y sus controladores nativos.',
      );
    } on PlatformException catch (error) {
      throw FormatException(
        error.message ?? 'No se pudo completar la operación.',
      );
    }
  }
}
