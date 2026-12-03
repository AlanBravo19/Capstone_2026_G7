import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:rutaalerta_movil/route_progress.dart';

void main() {
  final track = RouteTrack([
    [-73.05, -36.82],
    [-73.05, -36.821],
    [-73.049, -36.821],
  ]);
  test('GPS a mitad del tramo: conserva rumbo y distancia restantes', () {
    final first = track.locate(const LatLng(-36.8205, -73.05));
    expect(first.along, closeTo(55.6, 1));
    expect(first.offset, lessThan(1));
    expect(first.bearing.abs(), closeTo(180, 1));
    final next = track.locate(track.pointAt(150), previous: first.along);
    expect(next.along, closeTo(150, 1));
    expect(next.bearing, closeTo(90, 1));
  });
  test('el rumbo de la flecha gira progresivamente al pasar por una esquina', () {
    final corner = track.metres[1];
    final before = track.courseAt(corner - 12);
    final during = track.courseAt(corner);
    final after = track.courseAt(corner + 8);
    expect(before, closeTo(180, 0.01));
    expect(during, inExclusiveRange(90, 180));
    expect(after, closeTo(90, 0.01));
    for (var d = -12; d < 8; d++) {
      expect((track.courseAt(corner+d)-track.courseAt(corner+d+1)).abs(), lessThan(7));
    }
  });
  test('una posición ajena al recorrido queda separada del trazado', () {
    expect(
      track.locate(const LatLng(-36.822, -73.045)).offset,
      greaterThan(65),
    );
    expect(track.pointAt(track.metres.last + 250), track.points.last);
    expect(
      () => RouteTrack([
        [1, 2],
        [1, 2],
      ]),
      throwsFormatException,
    );
  });
  test('la línea comienza en el GPS proyectado y desaparece al llegar', () {
    final rest = track.remainingCoordinates(track.metres[1] + 10);
    final first = track.pointAt(track.metres[1] + 10);
    expect(rest, [[first.longitude, first.latitude], [-73.049, -36.821]]);
    expect(track.remainingCoordinates(track.metres[1]).length, 2);
    expect(track.remainingCoordinates(track.metres.last), isEmpty);
    expect(track.remainingCoordinates(0).length, 3);
  });
}
