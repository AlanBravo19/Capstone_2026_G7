import 'dart:convert';

import 'package:latlong2/latlong.dart';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rutaalerta_movil/api.dart';
import 'package:rutaalerta_movil/session.dart';
import 'package:rutaalerta_movil/panorama.dart';
import 'package:rutaalerta_movil/expanded.dart';
import 'package:rutaalerta_movil/help_points.dart';
import 'package:rutaalerta_movil/movilidad.dart';
import 'package:rutaalerta_movil/trip.dart';
import 'package:rutaalerta_movil/zonas_historicas.dart';

void main() {
  testWidgets('El cuartel más cercano se puede abrir en los tres navegadores', (
    t,
  ) async {
    // The asset bundle decodes large text assets on a background isolate.
    await t.runAsync(HelpPoints.load);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final nativeCalls = <String>[];
    final externalArgs = <Map>[];
    messenger.setMockMethodCallHandler(TripService.channel, (_) async => true);
    messenger.setMockMethodCallHandler(Mobility.channel, (call) async {
      nativeCalls.add(call.method);
      if (call.method == 'openNavigation') {
        externalArgs.add(call.arguments as Map);
      }
      return call.method == 'location'
          ? {'lat': -37.670, 'lon': -72.590}
          : null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(TripService.channel, null);
      messenger.setMockMethodCallHandler(Mobility.channel, null);
    });
    final session =
        Session(
            RutaApi(
              client: MockClient((r) async {
                final body = r.url.path.endsWith('/panorama')
                    ? '{"solicitudes":[],"antecedentes":[],"zonas":[]}'
                    : '[]';
                return http.Response(body, 200);
              }),
            ),
          )
          ..centroZonal = const LatLng(-37.670, -72.590)
          ..nombreZona = 'Mi ubicación';

    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: PanoramaZonal(session: session)),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Carabineros cerca de mí'));
    await t.pumpAndSettle();

    expect(find.text('Tenencia Renaico'), findsOneWidget);
    expect(find.textContaining('Más cercano'), findsOneWidget);
    expect(find.textContaining('desde tu GPS'), findsOneWidget);
    await t.tap(find.text('Emergencias · llamar al 133'));
    await t.pumpAndSettle();
    expect(nativeCalls, ['dialEmergency']);

    final marker = find.bySemanticsLabel(
      'Punto de ayuda más cercano · Tenencia Renaico',
    );
    for (final (label, provider) in [
      ('Google Maps', 'google'),
      ('Waze', 'waze'),
    ]) {
      await t.tap(find.text('Cómo llegar'));
      await t.pumpAndSettle();
      await t.tap(find.text(label));
      await t.pumpAndSettle();
      expect(find.byType(PlacesRoutesScreen), findsNothing);
      expect(externalArgs.last['provider'], provider);
      expect(externalArgs.last['lat'], closeTo(-37.670724, 0.000001));
      expect(externalArgs.last['lon'], closeTo(-72.589867, 0.000001));
      expect(externalArgs.last['originLat'], isNull);
      await t.tap(marker);
      await t.pumpAndSettle();
    }

    await t.tap(find.text('Cómo llegar'));
    await t.pumpAndSettle();
    await t.tap(find.text('RutaAlerta'));
    await t.pumpAndSettle();
    final screen = t.widget<PlacesRoutesScreen>(
      find.byType(PlacesRoutesScreen),
    );
    expect(screen.initialDestination?['nombre'], 'Tenencia Renaico');
    expect(
      screen.initialDestination?['latitud'],
      closeTo(-37.670724, 0.000001),
    );
    expect(
      screen.initialDestination?['longitud'],
      closeTo(-72.589867, 0.000001),
    );
    await t.tap(find.text('Cancelar'));
    await t.pumpAndSettle();
    await t.pageBack();
    await t.pumpAndSettle();
    expect(marker, findsOneWidget);
    await t.tap(find.byTooltip('Ocultar puntos de ayuda'));
    await t.pumpAndSettle();
    expect(marker, findsNothing);
  });

  testWidgets(
    'El mapa mantiene la fuente histórica y excluye el control de simulación',
    (t) async {
      final metodos = <String>[];
      final session = Session(
        RutaApi(
          client: MockClient((r) async {
            metodos.add(r.method);
            if (r.url.path.endsWith('/alertas-viales'))
              return http.Response(
                jsonEncode([
                  {
                    'id_aviso': 'a',
                    'tipo_vial': 'encerrona',
                    'lat': -36.60,
                    'lon': -72.10,
                    'vence_en': DateTime.now()
                        .toUtc()
                        .add(const Duration(minutes: 10))
                        .toIso8601String(),
                  },
                ]),
                200,
              );
            return http.Response.bytes(
              utf8.encode(
                jsonEncode({
                  'solicitudes': [
                    {
                      'latitud_sector': -36.601,
                      'longitud_sector': -72.10,
                      'zona_publicable': 'Sector de prueba',
                      'patente': 'DEMO',
                      'modelo': 'Ensayo',
                    },
                  ],
                  'zonas': [
                    {
                      'latitud': -36.60,
                      'longitud': -72.10,
                      'radio_m': 800,
                      'antecedentes': 4,
                      'encerronas': 1,
                      'nivel': 'alta',
                    },
                    {
                      'latitud': -36.62,
                      'longitud': -72.10,
                      'radio_m': 800,
                      'antecedentes': 2,
                      'encerronas': 1,
                      'nivel': 'moderada',
                    },
                  ],
                  'antecedentes': [
                    {
                      'latitud': -36.60,
                      'longitud': -72.10,
                      'radio_m': 300,
                      'titulo': 'Antecedente para prueba',
                      'zona': 'Sector de ensayo',
                      'nombre_fuente': 'Fuente de ensayo',
                      'fecha_publicacion': '2026-11-01',
                      'resumen': 'Antecedente revisado.',
                      'url_fuente': 'https://example.invalid/archivo',
                    },
                  ],
                }),
              ),
              200,
            );
          }),
        ),
      );
      session.centroZonal = const LatLng(-36.60, -72.10);
      session.nombreZona = 'Mi ubicación';
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ListView(children: [PanoramaZonal(session: session)]),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.text('Simular alerta de proximidad'), findsNothing);
      final circles = t
          .widget<CircleLayer<Object>>(find.byType(CircleLayer<Object>))
          .circles;
      expect(circles.map((c) => c.color.withValues(alpha: 1)).toSet(), {
        zonaModerada,
        zonaAlta,
        zonaActiva,
      });
      expect(find.text('1 vehículo'), findsNothing);
      await t.tap(find.text('Actividad en tu zona'));
      await t.pumpAndSettle();
      expect(find.text('1–3 antecedentes'), findsOneWidget);
      expect(find.text('4 o más antecedentes'), findsOneWidget);
      expect(find.text('1 vehículo'), findsOneWidget);
      expect(
        find.bySemanticsLabel('Vehículo en búsqueda · Sector de prueba'),
        findsOneWidget,
      );
      expect(
        find.bySemanticsLabel('Última ubicación consultada del teléfono'),
        findsOneWidget,
      );
      final source = find.text('Antecedente para prueba');
      await t.ensureVisible(source);
      await t.pumpAndSettle();
      await t.tap(source);
      await t.pumpAndSettle();
      expect(find.textContaining('Fuente de ensayo'), findsOneWidget);
      expect(metodos, ['GET', 'GET']);
      expect(
        find.bySemanticsLabel('Posible encerrona · Revisado por la central'),
        findsOneWidget,
      );
    },
  );
  testWidgets('La lista vacía no ofrece un vehículo ficticio', (t) async {
    var abrioMapa = false;
    final session = Session(
      RutaApi(
        client: MockClient((r) async {
          expect(r.method, 'GET');
          return http.Response('{"cercanos":[],"otras_zonas":[]}', 200);
        }),
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommunityScreen(
            session: session,
            openMap: () => abrioMapa = true,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(
      find.text('Sin solicitudes vigentes para esta búsqueda'),
      findsOneWidget,
    );
    expect(find.textContaining('DEMO01'), findsNothing);
    await t.tap(find.byTooltip('Ver mapa de zonas históricas'));
    expect(abrioMapa, isTrue);
  });

  testWidgets('Buscar por texto, enviar con el teclado y limpiar el filtro', (
    t,
  ) async {
    final queries = <String?>[];
    final session = Session(
      RutaApi(
        client: MockClient((request) async {
          queries.add(request.url.queryParameters['zona']);
          return http.Response('{"cercanos":[],"otras_zonas":[]}', 200);
        }),
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(body: CommunityScreen(session: session)),
      ),
    );
    await t.pumpAndSettle();
    final field = find.byType(TextField);
    await t.enterText(field, 'concepcion centro');
    await t.pump(const Duration(milliseconds: 400));
    await t.pumpAndSettle();
    expect(queries, [null, 'concepcion centro']);
    expect(find.text('Resultados para «concepcion centro»'), findsOneWidget);
    await t.enterText(field, 'Sector A');
    await t.testTextInput.receiveAction(TextInputAction.search);
    await t.pumpAndSettle();
    expect(queries, [null, 'concepcion centro', 'Sector A']);
    await t.tap(find.byTooltip('Limpiar búsqueda'));
    await t.pumpAndSettle();
    expect(queries, [null, 'concepcion centro', 'Sector A', null]);
  });
}
