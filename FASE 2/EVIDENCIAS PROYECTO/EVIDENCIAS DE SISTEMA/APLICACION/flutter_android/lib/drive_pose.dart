import 'dart:math' as math;

import 'package:maplibre_gl/maplibre_gl.dart';

import 'route_progress.dart';

/// Visual pose only. Reports and off-route checks keep the original GPS fix.
class DrivePose {
  LatLng? position, _anchor;
  double bearing;
  bool moving = false;
  DrivePose(this.bearing);

  void update(
    LatLng raw,
    LatLng target,
    double accuracy,
    double? speed, {
    double? routeBearing,
  }) {
    final anchor = _anchor;
    if (anchor == null) {
      _anchor = raw;
      position = target;
      bearing = routeBearing ?? bearing;
      return;
    }
    final displacement = RouteTrack.distance(anchor, raw);
    final threshold = speed != null && speed >= 2
        ? math.max(3.5, accuracy * .55)
        : math.max(9.0, accuracy * 1.4);
    moving = displacement >= threshold;
    if (!moving) return;
    _anchor = raw;
    final travel =
        math.atan2(
          (raw.longitude - anchor.longitude) * RouteTrack.scale(raw),
          (raw.latitude - anchor.latitude) * 111195,
        ) *
        180 /
        math.pi;
    final agreement = ((travel - (routeBearing ?? travel) + 540) % 360 - 180)
        .abs();
    final course = routeBearing != null && agreement < 70
        ? routeBearing
        : travel;
    final turn = (course - bearing + 540) % 360 - 180;
    if (turn.abs() > 3) bearing = (bearing + turn * .65 + 360) % 360;
    position = target;
  }
}
