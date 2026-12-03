import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:latlong2/latlong.dart';

import 'destination_search.dart';
import 'expanded.dart' show perform;
import 'movilidad.dart';
import 'session.dart';
import 'ui.dart';

const helpPointAsset = 'assets/navegacion/punto_ayuda.svg';
const helpPointSource =
    'https://geoportal.cl/geoportal/catalog/35003/cuarteles-de-carabineros';

class HelpPoint {
  const HelpPoint(
    this.position,
    this.name,
    this.kind,
    this.address,
    this.city,
    this.addressSource,
  );

  final LatLng position;
  final String name, kind, address, city;
  final String? addressSource;

  Destination get destination => {
    'nombre': name,
    'latitud': position.latitude,
    'longitud': position.longitude,
  };
}

class HelpPointDistance {
  const HelpPointDistance(this.point, this.meters);

  final HelpPoint point;
  final double meters;

  String get distance => meters < 1000
      ? '${meters.round()} m'
      : '${(meters / 1000).toStringAsFixed(1).replaceAll('.', ',')} km';
}

class HelpPoints {
  static List<HelpPoint>? _cached;

  static Future<List<HelpPoint>> load() async {
    if (_cached != null) return _cached!;
    final data = jsonDecode(
      await rootBundle.loadString('assets/cuarteles_carabineros.geojson'),
    ) as Map<String, dynamic>;
    return _cached = List.unmodifiable(
      (data['features'] as List).map((feature) {
        final coordinates = feature['geometry']['coordinates'] as List;
        final p = feature['properties'] as Map<String, dynamic>;
        return HelpPoint(
          LatLng(
            (coordinates[1] as num).toDouble(),
            (coordinates[0] as num).toDouble(),
          ),
          p['nombre'] as String,
          p['tipo'] as String,
          p['direccion'] as String,
          p['comuna'] as String,
          p['fuente_direccion'] as String?,
        );
      }),
    );
  }

  static List<HelpPointDistance> near(List<HelpPoint> points, LatLng origin) {
    const distance = Distance(roundResult: false);
    final ranked =
        points
            .map((p) => HelpPointDistance(p, distance(origin, p.position)))
            .where((p) => p.meters <= 30000)
            .toList()
          ..sort((a, b) => a.meters.compareTo(b.meters));
    return ranked.take(16).toList(growable: false);
  }
}

enum HelpNavigator { rutaAlerta, google, waze }

typedef HelpRoute = ({HelpPoint point, HelpNavigator navigator});

Future<void> openHelpRoute(
  BuildContext context,
  Session session,
  HelpRoute route, {
  bool replace = false,
}) async {
  final destination = route.point.destination;
  if (route.navigator == HelpNavigator.rutaAlerta) {
    final planner = MaterialPageRoute<void>(
      builder: (_) =>
          PlacesRoutesScreen(session: session, initialDestination: destination),
    );
    final navigation = Navigator.of(context);
    if (replace) {
      await navigation.pushReplacement<void, void>(planner);
    } else {
      await navigation.push(planner);
    }
    return;
  }
  try {
    await Mobility.navigate(route.navigator.name, destination);
    if (context.mounted && replace) Navigator.pop(context);
  } catch (error) {
    if (context.mounted) feedback(context, error);
  }
}

Future<HelpRoute?> showHelpPoints(
  BuildContext context,
  List<HelpPointDistance> points, {
  required bool fromGps,
  HelpPointDistance? selected,
}) => showModalBottomSheet<HelpRoute>(
  context: context,
  showDragHandle: true,
  isScrollControlled: true,
  builder: (sheetContext) => SafeArea(
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxHeight: MediaQuery.sizeOf(sheetContext).height * .72,
      ),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
        children: [
          Row(
            children: [
              SvgPicture.asset(helpPointAsset, width: 42, height: 48),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  selected == null ? 'Puntos de ayuda' : 'Carabineros de Chile',
                  style: Theme.of(sheetContext).textTheme.titleLarge,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            fromGps
                ? 'Distancias aproximadas desde tu GPS, en línea recta.'
                : 'Distancias aproximadas desde el sector del mapa.',
          ),
          const SizedBox(height: 12),
          if (points.isEmpty)
            const Text('No hay cuarteles en el catálogo a 30 km de aquí.'),
          for (final item in selected == null ? points : [selected])
            _HelpCard(
              item: item,
              nearest: item == points.firstOrNull,
              onRoute: () async {
                final navigator = await _chooseHelpNavigator(
                  sheetContext,
                  item.point,
                );
                if (sheetContext.mounted && navigator != null) {
                  Navigator.pop(sheetContext, (
                    point: item.point,
                    navigator: navigator,
                  ));
                }
              },
            ),
          if (selected != null && points.length > 1)
            TextButton(
              onPressed: () async {
                final point = await showHelpPoints(
                  sheetContext,
                  points,
                  fromGps: fromGps,
                );
                if (sheetContext.mounted && point != null) {
                  Navigator.pop(sheetContext, point);
                }
              },
              child: const Text('Ver otros cuarteles cercanos'),
            ),
          OutlinedButton.icon(
            onPressed: () => perform(sheetContext, Mobility.dialEmergency),
            icon: const Icon(Icons.call_outlined),
            label: const Text('Emergencias · llamar al 133'),
          ),
          TextButton(
            onPressed: () =>
                perform(sheetContext, () => Mobility.source(helpPointSource)),
            child: const Text(
              'Fuente · Carabineros de Chile / IDE Chile (2018)',
            ),
          ),
        ],
      ),
    ),
  ),
);

Future<HelpNavigator?> _chooseHelpNavigator(
  BuildContext context,
  HelpPoint point,
) => showDialog<HelpNavigator>(
  context: context,
  builder: (context) => SimpleDialog(
    title: const Text('Cómo llegar'),
    children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
        child: Text(point.name),
      ),
      for (final (navigator, label, icon) in const [
        (HelpNavigator.rutaAlerta, 'RutaAlerta', Icons.navigation_outlined),
        (HelpNavigator.google, 'Google Maps', Icons.map_outlined),
        (HelpNavigator.waze, 'Waze', Icons.directions_car_outlined),
      ])
        SimpleDialogOption(
          onPressed: () => Navigator.pop(context, navigator),
          child: Row(
            children: [
              Icon(icon),
              const SizedBox(width: 12),
              Expanded(child: Text(label)),
            ],
          ),
        ),
    ],
  ),
);

class _HelpCard extends StatelessWidget {
  const _HelpCard({
    required this.item,
    required this.nearest,
    required this.onRoute,
  });

  final HelpPointDistance item;
  final bool nearest;
  final VoidCallback onRoute;

  @override
  Widget build(BuildContext context) {
    final p = item.point;
    final theme = Theme.of(context);
    final source = p.addressSource;
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: GlassPanel(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                nearest ? 'Más cercano · ${item.distance}' : item.distance,
                style: theme.textTheme.labelLarge?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
              Text(p.name, style: theme.textTheme.titleMedium),
              Text('${p.kind} · ${p.city}'),
              if (p.address.isNotEmpty) Text(p.address),
              if (source != null)
                Wrap(
                  spacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    FilledButton.icon(
                      onPressed: onRoute,
                      icon: const Icon(Icons.directions_outlined),
                      label: const Text('Cómo llegar'),
                    ),
                    TextButton(
                      onPressed: () =>
                          perform(context, () => Mobility.source(source)),
                      child: const Text('Fuente de la dirección'),
                    ),
                  ],
                )
              else
                Text(
                  'Ubicación de referencia · dirección por confirmar',
                  style: theme.textTheme.bodySmall,
                ),
            ],
          ),
        ),
      ),
    );
  }
}
