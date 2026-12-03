import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as m;
import 'package:rutaalerta_movil/drive_screen.dart';
import 'package:rutaalerta_movil/trip.dart';

void main() {
  const onRoad = m.LatLng(-36.8200, -73.0500);
  const sideRoad = m.LatLng(-36.8200, -73.0520);
  const destination = m.LatLng(-36.8300, -73.0500);
  Map<String, dynamic> route(m.LatLng start, int duration) => {
    'distancia_m': 1200, 'duracion_s': duration,
    'geometria': {'type': 'LineString', 'coordinates': [
      [start.longitude, start.latitude], [destination.longitude, destination.latitude],
    ]},
  };

  for (final returnToRoad in [false, true]) {
    testWidgets('desvío con GPS y retorno antes de la respuesta=$returnToRoad', (t) async {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(TripService.channel, (_) async => true);
      addTearDown(() => messenger.setMockMethodCallHandler(TripService.channel, null));
      final pending = Completer<Map<String,dynamic>>();
      final locations = StreamController<m.UserLocation>.broadcast(sync:true);
      addTearDown(locations.close);
      final origins = <m.LatLng>[];
      await t.pumpWidget(MaterialApp(home: DriveScreen(
        route: route(onRoad, 150), zones: const [], destination: 'Trabajo',
        locations: locations.stream,
        reroute: (p) { origins.add(p); return pending.future; },
      )));
      await t.pump();
      final now = DateTime.now().subtract(const Duration(seconds: 12));
      void fix(m.LatLng p, int seconds, {double accuracy = 5}) {
        locations.add(
          m.UserLocation(position:p, timestamp:now.add(Duration(seconds:seconds)),
            horizontalAccuracy:accuracy, altitude:null, bearing:null, heading:null,
            speed:null, verticalAccuracy:null));
      }
      fix(onRoad, 0);
      fix(sideRoad, 1, accuracy: 100);
      fix(sideRoad, 2);
      fix(onRoad, 3);
      expect(origins, isEmpty);
      fix(sideRoad, 4);
      fix(sideRoad, 8);
      fix(sideRoad, 9);
      await t.pump();
      expect(origins, [sideRoad]);
      expect(find.text('Recalculando ruta'), findsOneWidget);
      if (returnToRoad) fix(onRoad, 10);
      pending.complete({'rutas':[route(sideRoad, 300)], 'zonas':[]});
      await t.pump();
      await t.pump();
      expect(find.textContaining(returnToRoad ? '3 min' : '5 min'), findsOneWidget);
      expect(find.text('Recalculando ruta'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  }
}
