import 'dart:convert';
import 'package:dbms/features/query/result_export.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('CSV escapa comillas y neutraliza fórmulas de texto', () {
    final content = encodeResult({
      'columns': ['nombre', 'valor'],
      'rows': [
        ["=CMD()", 'a,"b"\nc'],
        [-12, null],
      ],
    }, csv: true);
    expect(content, '"nombre","valor"\r\n"\'=CMD()","a,""b""\nc"\r\n"-12",""');
  });
  test('JSON conserva nulos y nombres duplicados', () {
    final data = {
      'columns': ['a', 'a'],
      'rows': [
        [null, 3],
      ],
    };
    expect(jsonDecode(encodeResult(data, csv: false)), data);
  });
}
