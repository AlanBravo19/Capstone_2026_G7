import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;
import 'package:rutaalerta_movil/drive_notice_overlay.dart';
import 'package:rutaalerta_movil/road_alert.dart';

void main() {
  testWidgets(
    'El aviso se dibuja sobre su coordenada y sigue los cambios de cámara',
    (t) async {
      final camera = ValueNotifier<int>(0);
      var pixel = const Point(130.0, 110.0);
      final row = <String, dynamic>{
        'id_aviso': 'abc',
        'lat': -36.6,
        'lon': -72,
        'tipo_vial': 'encerrona',
        'aportes': 2,
      };
      final location = <LatLng>[];
      Map? selected;
      await t.pumpWidget(
        MaterialApp(
          home: Align(
            alignment: Alignment.topLeft,
            child: SizedBox(
              width: 300,
              height: 250,
              child: DriveNoticeOverlay(
                notices: [row],
                camera: camera,
                project: (coords) async {
                  location.addAll(coords);
                  return [pixel];
                },
                onTap: (r) => selected = r,
              ),
            ),
          ),
        ),
      );
      await t.pump(const Duration(milliseconds: 40));
      await t.pump();
      final pin = find.byKey(const ValueKey('abc'));
      expect(location.single, const LatLng(-36.6, -72.0));
      expect(
        t.getBottomLeft(pin) + const Offset(RoadPin.width / 2, 0),
        const Offset(130, 110),
      );
      expect(t.widget<RoadArtwork>(find.byType(RoadArtwork)).kind, 'encerrona');
      await t.tap(pin);
      expect(selected, row);
      pixel = const Point(160.0, 80.0);
      camera.value++;
      await t.pump(const Duration(milliseconds: 40));
      await t.pump();
      expect(t.getBottomLeft(pin) + const Offset(RoadPin.width / 2, 0), const Offset(160, 80));
      pixel = const Point(-200.0, 20.0);
      camera.value++;
      await t.pump(const Duration(milliseconds: 40));
      await t.pump();
      expect(pin, findsNothing);
      await t.pumpWidget(const SizedBox());
      camera.dispose();
    },
  );

  testWidgets(
    'Seleccionar un aviso fuera del encuadre devuelve el punto correcto',
    (t) async {
      Map? selected;
      final row = <String, dynamic>{
        'id_aviso': 'lejos',
        'lat': -36.61,
        'lon': -72.11,
        'tipo_vial': 'peligro',
        'aportes': 3,
        'vence_en': DateTime.now()
            .toUtc()
            .add(const Duration(minutes: 20))
            .toIso8601String(),
      };
      await t.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (ctx) => TextButton(
              child: const Text('Avisos cercanos'),
              onPressed: () async {
                selected = await showRoadNotices(ctx, [row], selectOnMap: true);
              },
            ),
          ),
        ),
      );
      await t.tap(find.text('Avisos cercanos'));
      await t.pumpAndSettle();
      await t.tap(find.byTooltip('Ver en el mapa'));
      await t.pumpAndSettle();
      expect(selected, row);
    },
  );
}
