import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:rutaalerta_movil/drive_pose.dart';

void main() {
  test('El GPS detenido conserva la flecha y el giro cruza el norte por el arco corto', () {
    final pose = DrivePose(355);
    const origin = LatLng(-36.8, -73);
    pose.update(origin, origin, 6, 0, routeBearing: 355);
    const jitter = LatLng(-36.80002, -73.00001);
    pose.update(jitter, jitter, 6, 0, routeBearing: 160);
    expect(pose.position, origin);
    expect(pose.bearing, 355);
    const north = LatLng(-36.7998, -73);
    pose.update(north, north, 6, 8, routeBearing: 5);
    expect(pose.position, north);
    expect(pose.bearing, closeTo(1.5, .1));
    const east = LatLng(-36.7998, -72.9997);
    pose.update(east, east, 6, 8);
    expect(pose.bearing, inExclusiveRange(50, 75));
  });
}
