import 'dart:async';
import 'dart:math' show Point;

import 'package:flutter/material.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;

import 'road_alert.dart';

/// Uses the native camera's pitched and rotated projection, in logical pixels.
class DriveNoticeOverlay extends StatefulWidget {
  final List<Map<String, dynamic>> notices;
  final Listenable camera;
  final Future<List<Point>> Function(Iterable<LatLng>) project;
  final ValueChanged<Map<String, dynamic>> onTap;
  const DriveNoticeOverlay({
    super.key,
    required this.notices,
    required this.camera,
    required this.project,
    required this.onTap,
  });

  @override
  State<DriveNoticeOverlay> createState() => _DriveNoticeOverlayState();
}

class _DriveNoticeOverlayState extends State<DriveNoticeOverlay> {
  Map<String, Offset> positions = {};
  bool projecting = false, dirty = false;
  Timer? tick;

  @override
  void initState() {
    super.initState();
    widget.camera.addListener(schedule);
    schedule();
  }

  @override
  void didUpdateWidget(DriveNoticeOverlay old) {
    super.didUpdateWidget(old);
    if (old.camera != widget.camera) {
      old.camera.removeListener(schedule);
      widget.camera.addListener(schedule);
    }
    if (old.notices != widget.notices || old.project != widget.project)
      schedule();
  }

  void schedule() {
    if (!mounted || widget.notices.isEmpty) return;
    dirty = true;
    if (!projecting && tick == null) {
      tick = Timer(const Duration(milliseconds: 32), update);
    }
  }

  Future<void> update() async {
    tick = null;
    if (!mounted || widget.notices.isEmpty) return;
    dirty = false;
    projecting = true;
    final rows = widget.notices;
    try {
      final points = await widget.project(
        rows.map(
          (r) => LatLng(
            (r['lat'] as num).toDouble(),
            (r['lon'] as num).toDouble(),
          ),
        ),
      );
      if (!mounted || rows != widget.notices || rows.length != points.length)
        return;
      final next = <String, Offset>{};
      for (var i = 0; i < points.length; i++) {
        final p = points[i];
        if (p.x.isFinite && p.y.isFinite) {
          next[rows[i]['id_aviso'].toString()] = Offset(
            p.x.toDouble(),
            p.y.toDouble(),
          );
        }
      }
      setState(() => positions = next);
    } catch (_) {
      if (mounted && positions.isNotEmpty) setState(() => positions = {});
    } finally {
      projecting = false;
      if (dirty && mounted) schedule();
    }
  }

  @override
  void dispose() {
    tick?.cancel();
    widget.camera.removeListener(schedule);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, bounds) {
      return Stack(
        children: [
          for (final row in widget.notices)
            if (positions[row['id_aviso'].toString()] case final Offset point)
              if (point.dx >= -20 &&
                  point.dx <= bounds.maxWidth + 20 &&
                  point.dy >= 0 &&
                  point.dy <= bounds.maxHeight + 40)
                Positioned(
                  key: ValueKey<String>(row['id_aviso'].toString()),
                  left: point.dx - 21,
                  top: point.dy - 45,
                  child: Semantics(
                    button: true,
                    label:
                        '${roadLabels[row['tipo_vial']]} · ${roadSource(row)}',
                    child: GestureDetector(
                      onTap: () => widget.onTap(row),
                      behavior: HitTestBehavior.opaque,
                      child: SizedBox(
                        width: 42,
                        height: 45,
                        child: Column(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: roadColor(row['aportes'] ?? 1),
                                border: Border.all(
                                  color: Colors.white,
                                  width: 2,
                                ),
                                boxShadow: const [
                                  BoxShadow(
                                    color: Colors.black54,
                                    blurRadius: 4,
                                    offset: Offset(0, 2),
                                  ),
                                ],
                              ),
                              child: Icon(
                                roadIcon(row['tipo_vial']),
                                size: 22,
                                color: const Color(0xff222635),
                              ),
                            ),
                            Container(width: 3, height: 9, color: Colors.white),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
        ],
      );
    },
  );
}
