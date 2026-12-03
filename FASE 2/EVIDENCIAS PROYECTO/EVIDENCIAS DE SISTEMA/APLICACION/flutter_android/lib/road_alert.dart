import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:uuid/uuid.dart';

import 'session.dart';

const roadLabels = {
  'encerrona': 'Posible encerrona',
  'peligro': 'Peligro en la vía',
};
Color roadColor(int count) => count >= 3
    ? const Color(0xfff45258)
    : count == 2
    ? const Color(0xffff922c)
    : const Color(0xffffd44f);
class RoadArtwork extends StatelessWidget {
  final String kind;
  final double size;
  const RoadArtwork(this.kind, {super.key, this.size = 54});

  @override
  Widget build(BuildContext context) => SvgPicture.asset(
    'assets/navegacion/${kind == 'encerrona' ? 'encerrona' : 'peligro'}.svg',
    width: size, height: size, excludeFromSemantics: true,
  );
}

class RoadPin extends StatelessWidget {
  static const width = 52.0, height = 59.0;
  final Map row;
  final VoidCallback onTap;
  const RoadPin(this.row, {super.key, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final tone = roadColor(row['aportes'] ?? 1);
    return Semantics(
      button: true, label: '${roadLabels[row['tipo_vial']] ?? 'Aviso vial'} · ${roadSource(row)}',
      child: GestureDetector(
        onTap: onTap, behavior: HitTestBehavior.opaque,
        child: SizedBox(width: width,height: height,child: Stack(alignment: Alignment.topCenter,children:[
          Positioned(bottom: 3, child: Transform.rotate(angle: .785398,
            child: Container(width: 15,height: 15,color: tone))),
          Container(width: width,height: width,
            decoration: BoxDecoration(color: const Color(0xfffff8e8), shape: BoxShape.circle,
              border: Border.all(color: tone,width: 4),
              boxShadow: const [BoxShadow(color: Colors.black45,blurRadius: 4,offset: Offset(0,1))]),
            alignment: Alignment.center,child: RoadArtwork(row['tipo_vial'] ?? 'peligro',size: 42)),
        ])),
      ),
    );
  }
}
String roadSource(Map r) {
  final count = r['aportes'];
  if (count == null) return 'Revisado por la central';
  return count == 1 ? '1 persona lo reportó' : '$count personas lo reportaron';
}

typedef RoadCenter = ({double lat, double lon});

/// Poll only while the map is in use. Expired notices are removed even offline.
class RoadFeed with WidgetsBindingObserver {
  final Session session;
  final RoadCenter? Function() center;
  final void Function(List<Map<String, dynamic>>) changed;
  final Timer _timer;
  bool busy = false, closed = false, visible = true;
  List<Map<String, dynamic>> items = [];
  String signature = '';
  int epoch = 0;

  RoadFeed._(this.session, this.center, this.changed, this._timer);
  factory RoadFeed(
    Session session,
    RoadCenter? Function() center,
    void Function(List<Map<String, dynamic>>) changed,
  ) {
    late RoadFeed feed;
    final timer = Timer.periodic(
      const Duration(seconds: 4),
      (_) => feed.refresh(),
    );
    feed = RoadFeed._(session, center, changed, timer);
    WidgetsBinding.instance.addObserver(feed);
    return feed;
  }
  void dispose() {
    closed = true;
    _timer.cancel();
    WidgetsBinding.instance.removeObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    visible = state == AppLifecycleState.resumed;
    if (visible) refresh();
  }

  void publish(List<Map<String, dynamic>> rows) {
    final valid = rows
        .where(
          (r) =>
              DateTime.tryParse(r['vence_en']?.toString() ?? '')
                  ?.isAfter(DateTime.now()) ==
              true,
        )
        .toList();
    final sig = valid
        .map((r) => [r['id_aviso'], r['aportes'], r['vence_en']].join('/'))
        .join(',');
    items = valid;
    if (sig != signature && !closed) {
      signature = sig;
      changed(valid);
    }
  }

  Future<void> refresh({bool moved = false}) async {
    if (closed || !visible) return;
    if (moved) {
      epoch++;
      publish([]);
    }
    if (busy) return;
    publish(items);
    final at = center();
    if (at == null) return;
    final generation = epoch;
    busy = true;
    try {
      final rows = await session.api.request(
        '/alertas-viales?comunidad=true&lat=${at.lat.toStringAsFixed(2)}&lon=${at.lon.toStringAsFixed(2)}',
      ) as List;
      if (!closed && generation == epoch && visible)
        publish(
          rows
              .whereType<Map>()
              .map((r) => Map<String, dynamic>.from(r))
              .toList(),
        );
    } catch (_) {
      /* Existing notices still expire if offline. */
    } finally {
      busy = false;
      if (!closed && generation != epoch) unawaited(refresh());
    }
  }
}

class RoadReportSheet extends StatefulWidget {
  final Session session;
  final RoadCenter at;
  final DateTime observed;
  const RoadReportSheet({
    super.key,
    required this.session,
    required this.at,
    required this.observed,
  });
  @override
  State<RoadReportSheet> createState() => _RoadReportState();
}

class _RoadReportState extends State<RoadReportSheet> {
  String? kind;
  bool sending = false;
  String error = '', key = '', signature = '';
  Future<void> send() async {
    if (kind == null || sending) return;
    final identity = kind!;
    if (signature != identity) {
      signature = identity;
      key = const Uuid().v4();
    }
    setState(() {
      sending = true;
      error = '';
    });
    try {
      await widget.session.api.request(
        '/alertas-viales',
        method: 'POST',
        headers: {'Idempotency-Key': key},
        body: {
          'observado_en': widget.observed.toUtc().toIso8601String(),
          'vial': {
            'tipo': kind,
            'lat': double.parse(widget.at.lat.toStringAsFixed(3)),
            'lon': double.parse(widget.at.lon.toStringAsFixed(3)),
          },
        },
      );
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted)
        setState(() {
          sending = false;
          error = e.toString();
        });
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Avisar en la ruta',
            style: Theme.of(context).textTheme.titleLarge,
          ),
          const Text(
            'Si conduces, avisa cuando estés detenido. Con un vehículo verificado, tu aviso aparece en el mapa del sector.',
          ),
          Padding(padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start,children: [
              for (final entry in roadLabels.entries) ...[
                if (entry.key != roadLabels.keys.first) const SizedBox(width: 10),
                Expanded(child: Semantics(button: true, selected: kind == entry.key,
                  child: OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.onSurface,
                      backgroundColor: kind == entry.key ? Theme.of(context).colorScheme.primaryContainer : null,
                      side: BorderSide(color: kind == entry.key ? Theme.of(context).colorScheme.primary : Theme.of(context).dividerColor, width: 2),
                      padding: const EdgeInsets.symmetric(horizontal: 6,vertical: 10),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18))),
                    onPressed: sending ? null : () => setState(() => kind = entry.key),
                    child: Column(children:[
                      RoadArtwork(entry.key,size: 64),
                      Text(entry.value,textAlign: TextAlign.center),
                    ]),
                  ),
                )),
              ]
            ]),
          ),
          if (error.isNotEmpty) Text(error),
          FilledButton.icon(
            onPressed: kind == null || sending ? null : send,
            icon: const Icon(Icons.add_location_alt_outlined),
            label: Text(sending ? 'Publicando…' : 'Publicar en el mapa'),
          ),
        ],
      ),
    ),
  );
}

Future<Map<String, dynamic>?> showRoadNotices(
  BuildContext context,
  List<Map<String, dynamic>> rows, {
  bool selectOnMap = false,
}) {
  return showModalBottomSheet<Map<String, dynamic>>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final r in rows)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: roadColor(r['aportes'] ?? 1),
                child: RoadArtwork(r['tipo_vial'] ?? 'peligro',size: 36),
              ),
              onTap: selectOnMap ? () => Navigator.pop(ctx, r) : null,
              trailing: selectOnMap
                  ? const Tooltip(
                      message: 'Ver en el mapa',
                      child: Icon(Icons.map_outlined),
                    )
                  : null,
              title: Text(roadLabels[r['tipo_vial']] ?? 'Aviso vial'),
              subtitle: Text(
                'Sector aproximado · ${roadSource(r)} · hasta ${TimeOfDay.fromDateTime(DateTime.parse(r['vence_en']).toLocal()).format(ctx)}',
              ),
            ),
        ],
      ),
    ),
  );
}
