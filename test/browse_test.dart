import 'package:dbms/core/database_gateway.dart';
import 'package:dbms/core/workspace.dart';
import 'package:dbms/features/browse/browse_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class BrowseGateway implements DatabaseGateway {
  @override
  Future<dynamic> call(String method, [Json arguments = const {}]) async => {
    'entries': [
      {'key': '/app/uno', 'value': 'valor'},
    ],
    'more': true,
  };
}

void main() {
  testWidgets('etcd avisa del límite cuando quedan claves sin paginar', (
    tester,
  ) async {
    final workspace = Workspace(BrowseGateway())
      ..connections = [
        {'id': 'etcd', 'name': 'etcd local', 'dbType': 'etcd'},
      ]
      ..selectedId = 'etcd';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: BrowsePage(workspace: workspace)),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(FilledButton, 'Cargar datos'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Hay más resultados'), findsOneWidget);
    expect(find.text('Siguiente página'), findsNothing);
    expect(find.text('/app/uno'), findsOneWidget);
  });
}
