import 'package:maplibre_gl/maplibre_gl.dart';

import 'route_progress.dart';

/// Uses the same published centre and radius as the historical map layer.
class DriveZoneVisit {
  final Set<String> _inside = {};
  bool get inside => _inside.isNotEmpty;

  bool update(List zones, LatLng position, DateTime now) {
    final next = <String>{};
    for (final z in zones.whereType<Map>()) {
      if (z['origen'] == 'alerta' ||
          z['id_zona'] is! String ||
          z['latitud'] is! num ||
          z['longitud'] is! num ||
          z['radio_m'] is! num ||
          z['antecedentes'] is! num ||
          z['antecedentes'] < 1)
        continue;
      final id = z['id_zona'] as String;
      final expiry = DateTime.tryParse(z['vigente_hasta']?.toString() ?? '');
      if (expiry == null || !expiry.isAfter(now)) continue;
      final radius = (z['radio_m'] as num).toDouble();
      if (!radius.isFinite || radius <= 0) continue;
      final center = LatLng(z['latitud'].toDouble(), z['longitud'].toDouble());
      // A small exit margin prevents GPS jitter from repeating the warning.
      if (RouteTrack.distance(position, center) <=
          radius + (_inside.contains(id) ? 20 : 0))
        next.add(id);
    }
    final entered = !inside && next.isNotEmpty;
    _inside
      ..clear()
      ..addAll(next);
    return entered;
  }
}
