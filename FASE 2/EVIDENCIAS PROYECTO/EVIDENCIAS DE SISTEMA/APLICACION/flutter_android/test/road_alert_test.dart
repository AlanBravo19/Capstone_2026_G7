import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rutaalerta_movil/api.dart';
import 'package:rutaalerta_movil/road_alert.dart';
import 'package:rutaalerta_movil/session.dart';

void main() {
  testWidgets(
    'El aviso requiere una categoría y conserva su clave al reintentar',
    (tester) async {
      final sent = <http.Request>[];
      final session = Session(
        RutaApi(
          client: MockClient((r) async {
            if (r.url.path == '/organizaciones')
              return http.Response(
                '[{"id_organizacion":7,"nombre":"Central de ensayo"}]',
                200,
              );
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
      await tester.tap(find.text('Enviar a revisión'));
      await tester.pump();
      expect(sent, isEmpty);
      await tester.tap(find.text('Posible encerrona'));
      await tester.pump();
      await tester.tap(find.text('Enviar a revisión'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enviar a revisión'));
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
