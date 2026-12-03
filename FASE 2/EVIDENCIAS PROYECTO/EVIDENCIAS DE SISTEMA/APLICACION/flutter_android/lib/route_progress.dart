import 'dart:math' as math;

import 'package:maplibre_gl/maplibre_gl.dart';

class RouteTrack {
  final List<LatLng> points;
  final List<double> metres = [0];
  RouteTrack(List coordinates)
    : points = coordinates
          .map(
            (p) => LatLng((p[1] as num).toDouble(), (p[0] as num).toDouble()),
          )
          .toList() {
    if (points.length < 2)
      throw const FormatException('Falta el trazado de la ruta.');
    for (int i = 1; i < points.length; i++) {
      metres.add(metres.last + distance(points[i - 1], points[i]));
    }
    if (metres.last <= 0)
      throw const FormatException('La ruta no tiene longitud.');
  }
  static double scale(LatLng p) =>
      111195 * math.cos(p.latitude * math.pi / 180);
  static double distance(LatLng a, LatLng b) {
    final x = (b.longitude - a.longitude) * scale(a),
        y = (b.latitude - a.latitude) * 111195;
    return math.sqrt(x * x + y * y);
  }

  ({double along, double offset, double bearing}) locate(
    LatLng p, {
    double? previous,
  }) {
    double best = double.infinity, offset = 0, along = 0, bearing = 0;
    for (int i = 0; i < points.length - 1; i++) {
      final a = points[i], b = points[i + 1], k = scale(a);
      final x = (b.longitude - a.longitude) * k,
          y = (b.latitude - a.latitude) * 111195;
      final dx = (p.longitude - a.longitude) * k,
          dy = (p.latitude - a.latitude) * 111195;
      final len = x * x + y * y;
      if (len == 0) continue;
      final t = ((dx * x + dy * y) / len).clamp(0.0, 1.0);
      final error = math.sqrt(
        math.pow(dx - t * x, 2) + math.pow(dy - t * y, 2),
      );
      final at = metres[i] + t * (metres[i + 1] - metres[i]);
      // Prefer the previous section when two streets overlap at a crossing.
      final score =
          error +
          (previous == null ? 0 : math.min((at - previous).abs() * 0.025, 12));
      if (score < best) {
        best = score;
        offset = error;
        along = at;
        bearing = math.atan2(x, y) * 180 / math.pi;
      }
    }
    return (along: along, offset: offset, bearing: bearing);
  }

  /// A short tangent across the bend keeps the nose turning along the road.
  double courseAt(double metres) {
    final a = pointAt(metres - 8), b = pointAt(metres + 12);
    return math.atan2(
          (b.longitude - a.longitude) * scale(a),
          (b.latitude - a.latitude) * 111195,
        ) *
        180 /
        math.pi;
  }

  int _segmentStart(num at) {
    var lo = 0, hi = metres.length - 1;
    while (hi - lo > 1) {
      final mid = (lo + hi) ~/ 2;
      if (metres[mid] <= at) {
        lo = mid;
      } else {
        hi = mid;
      }
    }
    return lo;
  }

  List<List<double>> remainingCoordinates(double distance) {
    if (distance >= metres.last) return [];
    final start = pointAt(distance);
    return [
      [start.longitude, start.latitude],
      for (var i = _segmentStart(distance) + 1; i < points.length; i++)
        [points[i].longitude, points[i].latitude],
    ];
  }

  LatLng pointAt(double distance) {
    final at = distance.clamp(0, metres.last);
    final lo = _segmentStart(at), hi = lo + 1;
    final span = metres[hi] - metres[lo];
    final t = span == 0 ? 0 : (at - metres[lo]) / span;
    return LatLng(
      points[lo].latitude + (points[hi].latitude - points[lo].latitude) * t,
      points[lo].longitude + (points[hi].longitude - points[lo].longitude) * t,
    );
  }
}

String distanceLabel(double m) => m < 995
    ? '${(m / 10).round() * 10} m'
    : '${(m / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
