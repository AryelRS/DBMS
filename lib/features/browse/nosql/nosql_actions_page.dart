import 'dart:convert';

import 'package:flutter/material.dart';

import '../../../core/database_gateway.dart';
import '../../../core/widgets.dart';
import '../../../core/workspace.dart';

/// Editor acotado. [entry] conserva el documento original o detalle de la clave.
/// Devuelve `true` al guardar para que el explorador vuelva a cargar sus datos.
class NoSqlActionsPage extends StatefulWidget {
  const NoSqlActionsPage({
    super.key,
    required this.workspace,
    required this.connection,
    required this.database,
    this.collection = '',
    this.entry,
  });

  final Workspace workspace;
  final Json connection;
  final String database;
  final String collection;
  final dynamic entry;

  @override
  State<NoSqlActionsPage> createState() => _NoSqlActionsPageState();
}

class _NoSqlActionsPageState extends State<NoSqlActionsPage> {
  final form = GlobalKey<FormState>();
  final keyInput = TextEditingController();
  final value = TextEditingController();
  final field = TextEditingController();
  final member = TextEditingController();
  final score = TextEditingController();
  final index = TextEditingController();
  final seconds = TextEditingController();
  final lease = TextEditingController();
  bool busy = false;
  String? error;
  late String action;
  late final String original;
  String get type => '${widget.connection['dbType']}';
  bool get existing => widget.entry != null;
  bool get readOnly => widget.connection['readOnly'] == true;
  Json get detail => widget.entry is Map ? jsonMap(widget.entry) : {};
  String get redisType => '${detail['type'] ?? 'string'}';
  static const encoder = JsonEncoder.withIndent('  ');

  @override
  void initState() {
    super.initState();
    original = widget.entry is String
        ? widget.entry as String
        : encoder.convert(widget.entry ?? {});
    keyInput.text = '${detail['key'] ?? ''}';
    value.text = type == 'mongodb'
        ? original
        : type == 'etcd' || redisType == 'string'
        ? '${detail['value'] ?? ''}'
        : '';
    lease.text = '${detail['lease'] ?? '0'}';
    final ttl = detail['ttlMs'];
    if (ttl is num && ttl > 0) seconds.text = '${(ttl / 1000).ceil()}';
    action = actions.keys.first;
  }

  @override
  void dispose() {
    for (final controller in [
      keyInput,
      value,
      field,
      member,
      score,
      index,
      seconds,
      lease,
    ]) {
      controller.clear();
      controller.dispose();
    }
    super.dispose();
  }

  Map<String, String> get actions {
    if (type == 'mongodb') {
      return existing
          ? {'replace': 'Reemplazar documento', 'delete': 'Eliminar documento'}
          : {'insert': 'Insertar documento'};
    }
    if (type == 'etcd') {
      return {'put': 'Guardar clave', if (existing) 'delete': 'Eliminar clave'};
    }
    return {
      if (!existing || redisType == 'string')
        'set-string': 'Guardar cadena (string)',
      if (!existing || redisType == 'hash') ...{
        'hset': 'Guardar campo (hash)',
        if (existing) 'hdel': 'Eliminar campo (hash)',
      },
      if (!existing || redisType == 'list') ...{
        'rpush': 'Añadir al final (list)',
        if (existing) 'lset': 'Reemplazar por índice (list)',
      },
      if (!existing || redisType == 'set') ...{
        'sadd': 'Añadir miembro (set)',
        if (existing) 'srem': 'Eliminar miembro (set)',
      },
      if (!existing || redisType == 'zset') ...{
        'zadd': 'Guardar miembro y puntuación (zset)',
        if (existing) 'zrem': 'Eliminar miembro (zset)',
      },
      if (existing) ...{
        'expire': 'Cambiar caducidad (TTL)',
        'persist': 'Quitar caducidad',
        'delete': 'Eliminar clave',
      },
    };
  }

  bool get needsValue => [
    'set-string',
    'hset',
    'lset',
    'rpush',
    'put',
    'insert',
    'replace',
  ].contains(action);
  bool get needsField => ['hset', 'hdel'].contains(action);
  bool get needsMember => ['sadd', 'srem', 'zadd', 'zrem'].contains(action);
  String? requiredText(String? text) =>
      text == null || text.trim().isEmpty ? 'Este campo es obligatorio.' : null;

  String? validateDocument(String? text) {
    try {
      if (jsonDecode(text ?? '') is! Map) {
        return 'Introduce un objeto JSON, no una lista ni un valor suelto.';
      }
    } on FormatException {
      return 'El documento debe ser JSON válido (se admite Extended JSON).';
    }
    return null;
  }

  String? integer(String? text, {bool positive = false}) {
    final number = int.tryParse(text ?? '');
    if (number == null ||
        number < -2147483648 ||
        number > 2147483647 ||
        (positive && number <= 0)) {
      return positive
          ? 'Introduce segundos enteros entre 1 y 2147483647.'
          : 'Introduce un índice entero de 32 bits.';
    }
    return null;
  }

  Json request() => {
    'connectionId': widget.connection['id'],
    'action': action,
    if (type != 'etcd')
      'database': type == 'redis' && widget.database.isEmpty
          ? '0'
          : widget.database,
    if (type == 'mongodb') ...{
      'collection': widget.collection,
      if (existing) 'original': original,
      if (needsValue) 'document': value.text,
    } else ...{
      'key': keyInput.text,
      if (needsValue) 'value': value.text,
      if (needsField) 'field': field.text,
      if (needsMember) 'member': member.text,
      if (action == 'zadd') 'score': score.text,
      if (action == 'lset') 'index': int.parse(index.text),
      if (action == 'expire') 'seconds': int.parse(seconds.text),
      if (action == 'put') 'lease': lease.text,
    },
  };

  Future<void> submit() async {
    if (busy || readOnly || !form.currentState!.validate()) return;
    final payload = request();
    final label = actions[action]!;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final confirmed = await confirmAction(
        context,
        title: 'Revisar escritura',
        message:
            '$label\n${widget.connection['name']} · '
            '${widget.database}${widget.collection.isEmpty ? '' : ' / ${widget.collection}'}\n\n'
            '${type == 'mongodb' && existing ? 'El documento se identifica por su _id original. Un reemplazo elimina los campos omitidos.\n\n' : ''}'
            '${type == 'etcd' ? 'Se modifica solo la clave exacta; no se comprueba su revisión concurrente.\n\n' : ''}'
            '${type == 'redis' && !existing ? 'Si la clave ya existe, esta acción puede modificarla.\n\n' : ''}'
            '${encoder.convert(Map.of(payload)..remove('connectionId'))}',
        connectionName: widget.connection['isProduction'] == true
            ? '${widget.connection['name']}'
            : null,
      );
      if (!mounted || !confirmed) return;
      final response = await widget.workspace.gateway
          .call(type == 'mongodb' ? 'mongo' : type, {
            ...payload,
            'confirmedWrite': true,
            if (widget.connection['isProduction'] == true)
              'productionConfirmation': widget.connection['name'],
          });
      if (!mounted) return;
      String outcome = 'Escritura completada.';
      if (response is Map) {
        if (type == 'redis') {
          outcome = 'Resultado Redis: ${response['result']}.';
        }
        if (response.containsKey('modifiedCount')) {
          outcome = 'Documentos modificados: ${response['modifiedCount']}.';
        }
        if (response.containsKey('deletedCount')) {
          outcome = 'Documentos eliminados: ${response['deletedCount']}.';
        }
        if (response.containsKey('deleted')) {
          outcome = 'Claves eliminadas: ${response['deleted']}.';
        }
      }
      showMessage(context, outcome);
      Navigator.pop(context, true);
    } catch (failure) {
      if (mounted) setState(() => error = failure.toString());
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget input(
    String label,
    TextEditingController controller, {
    String? Function(String?)? validator,
    int maxLines = 1,
    String? helper,
  }) => Padding(
    padding: const EdgeInsets.only(top: 16),
    child: TextFormField(
      controller: controller,
      enabled: !busy,
      minLines: maxLines == 1 ? 1 : 4,
      maxLines: maxLines,
      validator: validator,
      decoration: InputDecoration(
        labelText: label,
        helperText: helper,
        helperMaxLines: 3,
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !busy,
    child: Scaffold(
      appBar: AppBar(
        title: Text(existing ? 'Detalle y edición' : 'Nuevo registro'),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 840),
          child: Form(
            key: form,
            child: ListView(
              padding: const EdgeInsets.all(20),
              children: [
                Text(
                  '${widget.connection['name']} · ${databaseTypes[type]}',
                  style: Theme.of(context).textTheme.titleLarge,
                ),
                if (widget.database.isNotEmpty || widget.collection.isNotEmpty)
                  Text(
                    [
                      widget.database,
                      widget.collection,
                    ].where((s) => s.isNotEmpty).join(' / '),
                  ),
                if (readOnly)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      'Conexión de solo lectura. Las escrituras están deshabilitadas.',
                    ),
                  ),
                if (existing) ...[
                  const SizedBox(height: 16),
                  if (type == 'redis') ...[
                    Text(
                      'Tipo: $redisType · TTL: ${ttlLabel(detail['ttlMs'])}',
                    ),
                    if (redisType != 'string')
                      const Text(
                        'Vista previa limitada de la colección; puede haber más elementos.',
                      ),
                  ],
                  ExpansionTile(
                    tilePadding: EdgeInsets.zero,
                    title: const Text('Datos originales'),
                    initiallyExpanded: readOnly,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: SelectableText(original),
                      ),
                    ],
                  ),
                ],
                if (!readOnly) ...[
                  const SizedBox(height: 16),
                  DropdownButtonFormField<String>(
                    initialValue: action,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Operación'),
                    items: actions.entries
                        .map(
                          (item) => DropdownMenuItem(
                            value: item.key,
                            child: Text(
                              item.value,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        )
                        .toList(),
                    onChanged: busy
                        ? null
                        : (selected) => setState(() {
                            action = selected!;
                            error = null;
                          }),
                  ),
                  if (type != 'mongodb')
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: TextFormField(
                        controller: keyInput,
                        readOnly: existing,
                        enabled: !busy,
                        validator: requiredText,
                        decoration: const InputDecoration(
                          labelText: 'Clave exacta',
                        ),
                      ),
                    ),
                  if (needsField)
                    input('Campo hash', field, validator: requiredText),
                  if (needsMember)
                    input('Miembro', member, validator: requiredText),
                  if (action == 'zadd')
                    input(
                      'Puntuación',
                      score,
                      validator: (text) {
                        final number = double.tryParse(text ?? '');
                        return number == null || !number.isFinite
                            ? 'Introduce una puntuación numérica finita.'
                            : null;
                      },
                    ),
                  if (action == 'lset')
                    input(
                      'Índice de lista',
                      index,
                      validator: integer,
                      helper:
                          'Empieza en 0; los índices negativos cuentan desde el final.',
                    ),
                  if (action == 'expire')
                    input(
                      'TTL en segundos',
                      seconds,
                      validator: (text) => integer(text, positive: true),
                    ),
                  if (needsValue)
                    input(
                      type == 'mongodb' ? 'Documento Extended JSON' : 'Valor',
                      value,
                      maxLines: 12,
                      validator: type == 'mongodb' ? validateDocument : null,
                    ),
                  if (action == 'put')
                    input(
                      'Identificador de lease',
                      lease,
                      validator: (text) {
                        final number = BigInt.tryParse(text ?? '');
                        return number == null ||
                                number < BigInt.zero ||
                                number > BigInt.parse('9223372036854775807')
                            ? 'Introduce 0 o un identificador positivo de 64 bits.'
                            : null;
                      },
                      helper:
                          '0 elimina el lease. Se conserva el lease original al editar.',
                    ),
                  if (action == 'delete')
                    const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: Text('Esta eliminación es permanente.'),
                    ),
                  if (error != null)
                    Padding(
                      padding: const EdgeInsets.only(top: 16),
                      child: Text(
                        error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: busy ? null : submit,
                    icon: const Icon(Icons.fact_check_outlined),
                    label: Text(busy ? 'Procesando…' : 'Revisar y confirmar'),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    ),
  );
}

String ttlLabel(dynamic milliseconds) {
  if (milliseconds == -1) return 'sin caducidad';
  if (milliseconds == -2) return 'clave inexistente';
  return '$milliseconds ms';
}
