import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rutaalerta_movil/api.dart';
import 'package:rutaalerta_movil/destination_search.dart';
import 'package:rutaalerta_movil/movilidad.dart';
import 'package:rutaalerta_movil/session.dart';
import 'package:rutaalerta_movil/trip.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final casa = {
    'tipo': 'casa',
    'nombre': 'Mi casa',
    'direccion': 'Dirección guardada',
    'latitud': -36.82,
    'longitud': -73.05,
  };
  Session session([MockClient? client]) => Session(
    RutaApi(
      client:
          client ??
          MockClient((_) async => http.Response(jsonEncode([casa]), 200)),
    ),
  )..profile = {'id_usuario': 12};

  tearDown(() {
    for (final ch in [Session.device, Mobility.channel, TripService.channel]) {
      messenger.setMockMethodCallHandler(ch, null);
    }
  });

  testWidgets(
    'el buscador reconoce «mi casa» y resuelve recientes guardados con su dirección actual',
    (t) async {
      final s = session();
      messenger.setMockMethodCallHandler(Session.device, (call) async {
        expect(call.arguments['user'], 12);
        if (call.method == 'recentPlaces')
          return jsonEncode([
            {'tipo': 'casa'},
            {'tipo': 'favorito'},
            {'nombre': 'Terminal', 'latitud': -36.9, 'longitud': -72.0},
          ]);
        return null;
      });
      Destination? selected;
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  selected = await Navigator.push<Destination>(
                    ctx,
                    MaterialPageRoute(
                      builder: (_) => DestinationSearch(session: s),
                    ),
                  );
                },
                child: const Text('Buscar'),
              ),
            ),
          ),
        ),
      );
      await t.tap(find.text('Buscar'));
      await t.pumpAndSettle();
      expect(find.text('Terminal'), findsOneWidget);
      await t.enterText(find.byType(TextField), 'mi casa');
      await t.pump();
      expect(find.text('Terminal'), findsNothing);
      await t.testTextInput.receiveAction(TextInputAction.search);
      await t.pumpAndSettle();
      expect(selected?['latitud'], casa['latitud']);
    },
  );

  testWidgets('una búsqueda antigua no reemplaza una dirección más reciente', (
    t,
  ) async {
    final old = Completer<List<Map>>();
    messenger.setMockMethodCallHandler(Session.device, (_) async => '[]');
    messenger.setMockMethodCallHandler(Mobility.channel, (call) async {
      return call.arguments['query'] == 'Destino uno'
          ? old.future
          : [
              {'address': 'Destino dos, Chillán', 'lat': -36.9, 'lon': -72.0},
            ];
    });
    await t.pumpWidget(
      MaterialApp(home: DestinationSearch(session: session())),
    );
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Destino uno');
    await t.tap(find.byTooltip('Buscar dirección'));
    await t.pump();
    await t.enterText(find.byType(TextField), 'Destino dos');
    await t.tap(find.byTooltip('Buscar dirección'));
    await t.pumpAndSettle();
    old.complete([
      {'address': 'Resultado antiguo', 'lat': 0.0, 'lon': 0.0},
    ]);
    await t.pumpAndSettle();
    expect(find.text('Destino dos, Chillán'), findsOneWidget);
    expect(find.text('Resultado antiguo'), findsNothing);
  });

  testWidgets(
    'desde el mapa calcula con GPS fresco y recuerda el destino solo después de confirmar',
    (t) async {
      Map? body;
      String? recent;
      final s = session(
        MockClient((r) async {
          if (r.url.path.endsWith('/lugares'))
            return http.Response(jsonEncode([casa]), 200);
          body = jsonDecode(r.body);
          return http.Response(
            jsonEncode({
              'rutas': [
                {'distancia_m': 2000, 'duracion_s': 300},
              ],
              'proveedor': 'OSRM',
              'nota': 'Prueba',
            }),
            200,
          );
        }),
      );
      messenger.setMockMethodCallHandler(
        TripService.channel,
        (_) async => true,
      );
      messenger.setMockMethodCallHandler(
        Mobility.channel,
        (_) async => {'lat': -36.91, 'lon': -72.85},
      );
      messenger.setMockMethodCallHandler(Session.device, (call) async {
        recent = call.arguments['entry'];
        return null;
      });
      await t.pumpWidget(
        MaterialApp(
          home: PlacesRoutesScreen(session: s, initialDestination: casa),
        ),
      );
      await t.pumpAndSettle();
      expect(recent, isNull);
      expect(body, isNull);
      await t.tap(find.text('Calcular'));
      await t.pumpAndSettle();
      expect(body?['origen']['latitud'], -36.91);
      expect(body?['destino']['longitud'], -73.05);
      expect(jsonDecode(recent!), {'tipo': 'casa'});
      expect(find.text('Navegar con RutaAlerta'), findsOneWidget);
    },
  );
}
