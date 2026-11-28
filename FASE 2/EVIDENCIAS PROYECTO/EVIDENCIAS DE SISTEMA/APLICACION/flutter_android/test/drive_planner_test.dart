import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:rutaalerta_movil/api.dart';
import 'package:rutaalerta_movil/drive_example.dart';
import 'package:rutaalerta_movil/movilidad.dart';
import 'package:rutaalerta_movil/session.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('el ensayo carga su propia zona y recorrido', () async {
    final screen = await loadDriveExample();
    expect(screen.replay && screen.simulatedZones, isTrue);
    expect(screen.zones.single['id_zona'], 'ensayo-local');
    expect(screen.route['indicaciones'], isNotEmpty);
  });

  for (final reverse in [false, true]) {
    testWidgets('calcula un recorrido guardado en sentido inverso=$reverse', (t) async {
      final places = [
        {'tipo':'casa','nombre':'Casa','latitud':-36.82,'longitud':-73.05},
        {'tipo':'trabajo','nombre':'Trabajo','latitud':-36.83,'longitud':-73.04},
      ];
      Map? sent;
      final session = Session(RutaApi(client:MockClient((r) async {
        if (r.url.path.endsWith('/lugares')) return http.Response(jsonEncode(places),200);
        expect(r.url.path.endsWith('/rutas/calcular'),isTrue);
        sent=jsonDecode(r.body);
        return http.Response(jsonEncode({'rutas':[
          {'distancia_m':900,'duracion_s':160,'cruces_zonas':1}
        ],'proveedor':'OSRM','nota':'Recorrido calculado'}),200);
      })));
      await t.pumpWidget(MaterialApp(home:PlacesRoutesScreen(session:session)));
      await t.pumpAndSettle();
      expect(find.byTooltip('Más opciones de navegación'), findsOneWidget);
      await t.tap(find.byTooltip('Más opciones de navegación'));
      await t.pumpAndSettle();
      expect(find.text('Probar navegación y aviso de voz'),findsOneWidget);
      await t.tapAt(const Offset(10,10));
      await t.pumpAndSettle();
      await t.tap(find.text(reverse?'De Trabajo a Casa':'De Casa a Trabajo'));
      await t.pumpAndSettle();
      final button=find.text('Ver alternativas de ruta');
      await t.ensureVisible(button);await t.tap(button);await t.pumpAndSettle();
      await t.tap(find.text('Calcular'));await t.pumpAndSettle();
      expect(sent?['origen']['latitud'],places[reverse?1:0]['latitud']);
      expect(sent?['destino']['latitud'],places[reverse?0:1]['latitud']);
      await t.scrollUntilVisible(find.text('Navegar con RutaAlerta'),150);
      final external=find.text('Otras aplicaciones de navegación');
      await t.scrollUntilVisible(external,150);await t.tap(external);await t.pumpAndSettle();
      expect(find.text('Google Maps'),findsOneWidget);
      expect(find.text('Waze'),findsOneWidget);
    });
  }
}
