import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:rutaalerta_movil/drive_zone.dart';

void main() {
  final now = DateTime.utc(2026, 11, 28);
  final zone = {
    'id_zona': 'demo',
    'latitud': 0,
    'longitud': 0,
    'radio_m': 95,
    'antecedentes': 4,
    'vigente_hasta': '2026-11-29T00:00:00Z',
  };
  LatLng east(double m) => LatLng(0, m / 111195);
  test('entrada, borde con ruido, salida y nueva entrada', () {
    final visit = DriveZoneVisit();
    bool step(double m) => visit.update([zone], east(m), now);
    expect(step(150), false);
    expect(step(94), true);
    expect(step(0), false);
    expect(step(105), false);
    expect(visit.inside, true);
    expect(step(116), false);
    expect(visit.inside, false);
    expect(step(90), true);
  });
  test('excluye alertas de vehículos y zonas vencidas', () {
    final visit = DriveZoneVisit();
    expect(
      visit.update(
        [
          {...zone, 'origen': 'alerta'},
        ],
        east(0),
        now,
      ),
      false,
    );
    expect(
      visit.update([zone], east(0), now.add(const Duration(days: 1))),
      false,
    );
  });
  test('zonas solapadas mantienen un solo aviso', () {
    final visit = DriveZoneVisit();
    expect(visit.update([zone], east(0), now), true);
    expect(
      visit.update(
        [
          zone,
          {...zone, 'id_zona': 'otra'},
        ],
        east(0),
        now,
      ),
      false,
    );
  });
}
