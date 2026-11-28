import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'movilidad.dart';
import 'session.dart';

typedef Destination = Map<String, dynamic>;

class DestinationHistory {
  static int? account(Session s) => s.profile?['id_usuario'] as int?;

  static Future<List<Destination>> read(Session s) async {
    final user = account(s);
    if (user == null) return [];
    final data = await Session.device.invokeMethod<String>('recentPlaces', {
      'user': user,
    });
    if (data == null) return [];
    return (jsonDecode(data) as List)
        .map((e) => Map<String, dynamic>.from(e as Map))
        .toList();
  }

  static Future<void> remember(Session s, Destination place) async {
    final user = account(s);
    if (user == null) return;
    final type = place['tipo'];
    final entry = type == null
        ? {
            'nombre': place['nombre'],
            'latitud': place['latitud'],
            'longitud': place['longitud'],
          }
        : {'tipo': type};
    try {
      await Session.device.invokeMethod<void>('rememberPlace', {
        'user': user,
        'entry': jsonEncode(entry),
      });
    } on PlatformException {
      /* A storage failure must not interrupt navigation. */
    } on MissingPluginException {
      /* Other platforms can still navigate. */
    }
  }

  static Future<void> clear(Session s) async {
    final user = account(s);
    if (user != null)
      await Session.device.invokeMethod<void>('clearRecentPlaces', {
        'user': user,
      });
  }
}

class DestinationSearch extends StatefulWidget {
  final Session session;
  const DestinationSearch({super.key, required this.session});
  @override
  State<DestinationSearch> createState() => _DestinationSearchState();
}

class _DestinationSearchState extends State<DestinationSearch> {
  final field = TextEditingController();
  List<Destination> places = [], recent = [], found = [];
  String error = '', historyError = '', searchError = '';
  bool loading = true, searching = false;
  int request = 0;

  @override
  void initState() {
    super.initState();
    load();
  }

  @override
  void dispose() {
    field.dispose();
    super.dispose();
  }

  Future<void> load() async {
    if (mounted)
      setState(() {
        loading = true;
        error = '';
        historyError = '';
      });
    try {
      final data = await widget.session.api.request('/lugares') as List;
      if (mounted)
        setState(
          () => places = data
              .map((e) => Map<String, dynamic>.from(e as Map))
              .toList(),
        );
    } catch (_) {
      if (mounted)
        setState(() => error = 'No se pudieron cargar tus lugares guardados.');
    }
    if (!mounted) return;
    try {
      final data = await DestinationHistory.read(widget.session);
      if (mounted) setState(() => recent = data);
    } catch (_) {
      if (mounted)
        setState(
          () => historyError =
              'No se pudieron leer los recientes de este teléfono.',
        );
    }
    if (mounted) setState(() => loading = false);
  }

  String normalize(String s) => s
      .toLowerCase()
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u');
  bool matches(String value) {
    final words = normalize(field.text.trim())
        .split(RegExp(r'\s+'))
        .where((w) => !['mi', 'a', 'ir', 'quiero', 'la', 'el'].contains(w));
    return words.every(normalize(value).contains);
  }

  void select(Destination d) => Navigator.pop(context, d);
  Future<void> saved(String type) async {
    final current = places.where((p) => p['tipo'] == type).firstOrNull;
    if (current != null) {
      select(current);
      return;
    }
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => PlaceEditor(session: widget.session, type: type),
      ),
    );
    if (!mounted) return;
    await load();
    if (!mounted) return;
    final added = places.where((p) => p['tipo'] == type).firstOrNull;
    if (added != null) select(added);
  }

  Future<void> search() async {
    final q = field.text.trim();
    if (q.isEmpty) return;
    for (final type in ['casa', 'trabajo']) {
      if ([
        '$type',
        'mi $type',
        'ir a $type',
        'ir a mi $type',
        'quiero ir a mi $type',
      ].contains(normalize(q))) {
        if (!loading && error.isEmpty) await saved(type);
        return;
      }
    }
    if (q.length < 5) {
      setState(() => searchError = 'Escribe una dirección y su comuna.');
      return;
    }
    final ticket = ++request;
    setState(() {
      searching = true;
      searchError = '';
      found = [];
    });
    try {
      final rows = await Mobility.channel.invokeListMethod<Map>('geocode', {
        'query': q,
      });
      if (!mounted || ticket != request) return;
      setState(() {
        found = [
          for (final row in rows ?? <Map>[])
            if (row['lat'] is num && row['lon'] is num)
              {
                'nombre': row['address'] ?? q,
                'latitud': row['lat'],
                'longitud': row['lon'],
              },
        ];
        if (found.isEmpty) searchError = 'No encontramos esa dirección. Prueba con la comuna o marca un punto en el mapa.';
      });
    } catch (_) {
      if (mounted && ticket == request)
        setState(
          () => searchError = 'La búsqueda de direcciones no está disponible. Puedes marcar un punto en el mapa.',
        );
    } finally {
      if (mounted && ticket == request) setState(() => searching = false);
    }
  }

  Future<void> pickPoint() async {
    final center = widget.session.centroZonal;
    final point = await Navigator.push<Map<String, double>>(
      context,
      MaterialPageRoute(
        builder: (_) => PointPicker(
          initialLat: center?.latitude,
          initialLon: center?.longitude,
        ),
      ),
    );
    if (mounted && point != null)
      select({
        'nombre': 'Punto en el mapa',
        'latitud': point['lat'],
        'longitud': point['lon'],
      });
  }

  Iterable<Widget> savedTiles() sync* {
    for (final (type, title, icon) in [
      ('casa', 'Casa', Icons.home_outlined),
      ('trabajo', 'Trabajo', Icons.work_outline),
      ('favorito', 'Favorito', Icons.star_outline),
    ]) {
      final place = places.where((p) => p['tipo'] == type).firstOrNull;
      if (place == null && type == 'favorito') continue;
      final name = place?['nombre']?.toString() ?? '';
      final address = place?['direccion']?.toString() ?? '';
      if (!matches('$title $name $address')) continue;
      yield ListTile(
        leading: Icon(icon),
        title: Text(title),
        subtitle: Text(
          place == null
              ? 'Configurar lugar'
              : (address.isEmpty ? name : address),
        ),
        onTap: () => saved(type),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final recentPlaces = <Destination>[];
    for (final entry in recent) {
      final d = entry['tipo'] == null
          ? entry
          : places.where((p) => p['tipo'] == entry['tipo']).firstOrNull;
      if (d != null &&
          matches("${d['tipo'] ?? ''} ${d['nombre']} ${d['direccion'] ?? ''}"))
        recentPlaces.add(d);
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Elegir destino')),
      body: SafeArea(
        child: ListView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.all(16),
          children: [
            TextField(
              controller: field,
              autofocus: true,
              maxLength: 300,
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                labelText: '¿A dónde vas?',
                hintText: 'Casa, trabajo o dirección',
                counterText: '',
                suffixIcon: IconButton(
                  tooltip: 'Buscar dirección',
                  icon: const Icon(Icons.search),
                  onPressed: search,
                ),
              ),
              onChanged: (_) => setState(() {
                request++;
                searching = false;
                found = [];
                searchError = '';
              }),
              onSubmitted: (_) => search(),
            ),
            if (searching || loading) const LinearProgressIndicator(),
            if (searchError.isNotEmpty) Text(searchError),
            for (final d in found)
              ListTile(
                leading: const Icon(Icons.place_outlined),
                title: Text(d['nombre']),
                onTap: () => select(d),
              ),
            if (error.isNotEmpty)
              ListTile(
                title: Text(error),
                trailing: TextButton(
                  onPressed: load,
                  child: const Text('Reintentar'),
                ),
              ),
            if (!loading && error.isEmpty) ...savedTiles(),
            if (historyError.isNotEmpty) Text(historyError),
            if (recentPlaces.isNotEmpty) ...[
              Row(
                children: [
                  Expanded(
                    child: Text(
                      'Recientes',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  TextButton(
                    onPressed: () async {
                      try {
                        await DestinationHistory.clear(widget.session);
                        if (mounted) setState(() => recent = []);
                      } catch (_) {
                        if (mounted)
                          setState(
                            () => historyError =
                                'No se pudo borrar el historial.',
                          );
                      }
                    },
                    child: const Text('Borrar recientes'),
                  ),
                ],
              ),
              for (final d in recentPlaces)
                ListTile(
                  leading: const Icon(Icons.history),
                  title: Text(d['nombre']),
                  onTap: () => select(d),
                ),
            ],
            ListTile(
              leading: const Icon(Icons.add_location_alt_outlined),
              title: const Text('Marcar destino en el mapa'),
              onTap: pickPoint,
            ),
          ],
        ),
      ),
    );
  }
}
