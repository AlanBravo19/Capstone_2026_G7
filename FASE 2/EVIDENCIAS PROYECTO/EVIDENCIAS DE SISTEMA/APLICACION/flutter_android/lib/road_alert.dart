import 'dart:async';

import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';

import 'session.dart';

const roadLabels = {
  'encerrona': 'Posible encerrona',
  'peligro': 'Peligro en la vía',
};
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
      const Duration(seconds: 20),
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
    final sig = valid.map((r) => r['id_aviso']).join(',');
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
        '/alertas-viales?lat=${at.lat.toStringAsFixed(2)}&lon=${at.lon.toStringAsFixed(2)}',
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
  late Future<dynamic> organizations = widget.session.api.request(
    '/organizaciones',
  );
  int? recipient;
  String? kind;
  bool sending = false;
  String error = '', key = '', signature = '';
  Future<void> send(int org) async {
    if (kind == null || sending) return;
    final identity = '$org/$kind';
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
        '/avisos-testigo',
        method: 'POST',
        headers: {'Idempotency-Key': key},
        body: {
          'id_organizacion': org,
          'perspectiva': 'testigo',
          'observado_en': widget.observed.toUtc().toIso8601String(),
          'zona': 'Sector del trayecto',
          'descripcion': 'Aviso rápido: ${roadLabels[kind]}.',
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
            'Si conduces, avisa cuando estés detenido. Se enviará el sector aproximado para revisión.',
          ),
          Wrap(
            spacing: 8,
            children: [
              for (final entry in roadLabels.entries)
                ChoiceChip(
                  label: Text(entry.value),
                  selected: kind == entry.key,
                  onSelected: sending
                      ? null
                      : (_) => setState(() => kind = entry.key),
                ),
            ],
          ),
          FutureBuilder<dynamic>(
            future: organizations,
            builder: (context, snap) {
              if (snap.hasError)
                return TextButton(
                  onPressed: () => setState(
                    () => organizations = widget.session.api.request(
                      '/organizaciones',
                    ),
                  ),
                  child: const Text('Reintentar carga de centrales'),
                );
              if (!snap.hasData) return const LinearProgressIndicator();
              final list = snap.data as List;
              if (list.isEmpty)
                return const Text(
                  'No hay una central disponible para recibir el aviso.',
                );
              final org = list.length == 1
                  ? list.first['id_organizacion'] as int
                  : recipient;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (list.length == 1)
                    Text('Central: ${list.first['nombre']}')
                  else
                    DropdownButtonFormField<int>(
                      decoration: const InputDecoration(
                        labelText: 'Central que recibirá el aviso',
                      ),
                      isExpanded: true,
                      initialValue: recipient,
                      items: [
                        for (final o in list)
                          DropdownMenuItem(
                            value: o['id_organizacion'] as int,
                            child: Text(o['nombre']),
                          ),
                      ],
                      onChanged: sending
                          ? null
                          : (v) => setState(() => recipient = v),
                    ),
                  if (error.isNotEmpty) Text(error),
                  FilledButton.icon(
                    onPressed: kind == null || org == null || sending
                        ? null
                        : () => send(org),
                    icon: const Icon(Icons.send_rounded),
                    label: Text(sending ? 'Enviando…' : 'Enviar a revisión'),
                  ),
                ],
              );
            },
          ),
        ],
      ),
    ),
  );
}

void showRoadNotices(BuildContext context, List<Map<String, dynamic>> rows) {
  showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (ctx) => SafeArea(
      child: ListView(
        shrinkWrap: true,
        children: [
          for (final r in rows)
            ListTile(
              leading: const Icon(Icons.warning_amber_rounded),
              title: Text(roadLabels[r['tipo_vial']] ?? 'Aviso vial'),
              subtitle: Text(
                'Sector aproximado · revisado por la central · hasta ${TimeOfDay.fromDateTime(DateTime.parse(r['vence_en']).toLocal()).format(ctx)}',
              ),
            ),
        ],
      ),
    ),
  );
}
