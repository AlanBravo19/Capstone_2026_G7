import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rutaalerta_movil/api.dart';
import 'package:rutaalerta_movil/road_alert.dart';
import 'package:rutaalerta_movil/session.dart';

void main() {
  test('Color e icono distinguen corroboración y categoría', () {
    expect({roadColor(1), roadColor(2), roadColor(3)}.length, 3);
    expect(roadColor(4), roadColor(3));
  });
  testWidgets('El mismo marcador cambia al llegar otra corroboración', (
    tester,
  ) async {
    await tester.pumpWidget(const MaterialApp(home: Scaffold()));
    final queries = <String?>[];
    var count = 1;
    final updates = <int>[];
    final until = DateTime.now()
        .toUtc()
        .add(const Duration(minutes: 30))
        .toIso8601String();
    final session = Session(
      RutaApi(
        client: MockClient((r) async {
          queries.add(r.url.queryParameters['comunidad']);
          return http.Response(
            jsonEncode([
              {
                'id_aviso': 'uno',
                'tipo_vial': 'peligro',
                'lat': -36.6,
                'lon': -72.1,
                'aportes': count,
                'vence_en': until,
              },
            ]),
            200,
          );
        }),
      ),
    );
    final feed = RoadFeed(
      session,
      () => (lat: -36.6, lon: -72.1),
      (rows) => updates.add(rows.single['aportes'] as int),
    );
    try {
      await feed.refresh();
      count = 2;
      await tester.pump(const Duration(seconds: 4));
      await tester.pump(const Duration(milliseconds: 50));
      expect(queries, [
        'true',
        'true',
      ], reason: 'Consultas periódicas con el mapa visible');
      expect(updates, [1, 2]);
    } finally {
      feed.dispose();
    }
  });
  testWidgets(
    'El aviso requiere una categoría y conserva su clave al reintentar',
    (tester) async {
      final sent = <http.Request>[];
      final session = Session(
        RutaApi(
          client: MockClient((r) async {
            expect(r.url.path, '/alertas-viales');
            sent.add(r);
            return sent.length == 1
                ? http.Response('{"detail":"Intenta nuevamente"}', 503)
                : http.Response('{}', 201);
          }),
        ),
      );
      final now = DateTime.now().toUtc();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showModalBottomSheet<bool>(
                  context: ctx,
                  builder: (_) => RoadReportSheet(
                    session: session,
                    at: (lat: -36.60583, lon: -72.10416),
                    observed: now,
                  ),
                ),
                child: const Text('Avisar'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Avisar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Publicar en el mapa'));
      await tester.pump();
      expect(sent, isEmpty);
      expect(tester.widgetList<RoadArtwork>(find.byType(RoadArtwork)).map((a) => a.kind),
          ['encerrona', 'peligro']);
      await tester.tap(find.text('Posible encerrona'));
      await tester.pump();
      await tester.tap(find.text('Publicar en el mapa'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Publicar en el mapa'));
      await tester.pumpAndSettle();
      expect(sent.length, 2);
      expect(sent.first.headers['Idempotency-Key'], isNotEmpty);
      expect(
        sent.last.headers['Idempotency-Key'],
        sent.first.headers['Idempotency-Key'],
      );
      expect(sent.last.body, sent.first.body);
      expect(jsonDecode(sent.last.body)['vial'], {
        'tipo': 'encerrona',
        'lat': -36.606,
        'lon': -72.104,
      });
      expect(find.text('Avisar en la ruta'), findsNothing);
    },
  );
}
