import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import 'session.dart';
import 'road_alert.dart';
import 'expanded.dart';
import 'ui.dart';
import 'location_picker.dart';
import 'destination_search.dart';
import 'help_points.dart';
import 'movilidad.dart';
import 'zonas_historicas.dart';

import 'dart:math' as math;

class PanoramaZonal extends StatefulWidget {
  final Session session;
  final bool compacto;
  final VoidCallback? ampliar;
  const PanoramaZonal({
    super.key,
    required this.session,
    this.compacto = false,
    this.ampliar,
  });
  @override
  State<PanoramaZonal> createState() => _PanoramaZonalState();
}

class _PanoramaZonalState extends State<PanoramaZonal> {
  static const ciudades = {
    'Chillán': LatLng(-36.606, -72.104),
    'Concepción': LatLng(-36.827, -73.05),
    'Santiago': LatLng(-33.45, -70.66),
  };
  final mapa = MapController();
  late final RoadFeed roadFeed;
  List<Map<String,dynamic>> notices=[];
  late LatLng centro;
  late String sector;
  List<dynamic> solicitudes = [], historia = [], zonas = [];
  bool escenarioDemo = false;
  String? error;
  bool cargando = false, gpsOcupado = false;
  bool activityOpen = false;
  bool helpVisible = false, helpLoading = false;
  List<HelpPoint> helpCatalog = [];
  List<HelpPointDistance> nearbyHelp = [];
  int peticion = 0;
  @override
  void initState() {
    super.initState();
    centro = widget.session.centroZonal ?? const LatLng(-33, -71);
    sector = widget.session.nombreZona;
    roadFeed=RoadFeed(widget.session,()=>widget.session.centroZonal==null?null:(lat:centro.latitude,lon:centro.longitude),
      (rows){if(mounted)setState(()=>notices=rows);});
    if (widget.session.centroZonal != null) {
      cargar();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) ubicar(inicial: true);
      });
    }
  }

  @override
  void dispose() {
    roadFeed.dispose();
    mapa.dispose();
    super.dispose();
  }

  Future<void> cargar() async {
    roadFeed.refresh(moved:true);
    final turno = ++peticion;
    setState(() {
      cargando = true;
      error = null;
      solicitudes = [];
      historia = [];
      zonas = [];
      escenarioDemo = false;
    });
    try {
      final data = await widget.session.api.request(
        '/territorio/panorama?lat=${centro.latitude.toStringAsFixed(2)}&lon=${centro.longitude.toStringAsFixed(2)}',
      );
      if (!mounted || turno != peticion) return;
      setState(() {
        solicitudes = List.of(data['solicitudes']);
        historia = List.of(data['antecedentes']);
        zonas = List.of(data['zonas'] as List? ?? []);
        escenarioDemo = data['simulacion'] == true;
      });
    } catch (_) {
      if (mounted && turno == peticion) {
        setState(() => error = 'No se pudieron cargar los eventos.');
      }
    } finally {
      if (mounted && turno == peticion) setState(() => cargando = false);
    }
  }

  void detalleZona(Map item) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (_) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 28),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                escenarioDemo
                    ? 'Zona ficticia · ${item['sector']}'
                    : '${item['sector']}',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              Text(
                '${item['antecedentes']} antecedentes revisados · radio ${item['radio_m']} m',
              ),
              if (((item['encerronas'] as num?) ?? 0) > 0)
                Text(
                  'Encerronas entre los antecedentes: ${item['encerronas']}',
                ),
              const Text('Concentración aproximada de los últimos 365 días.'),
            ],
          ),
        ),
      ),
    );
  }

  void cambiar(String nombre, LatLng posicion) {
    setState(() {
      sector = nombre;
      centro = posicion;
      if (helpVisible) nearbyHelp = HelpPoints.near(helpCatalog, centro);
    });
    widget.session.centroZonal = centro;
    widget.session.nombreZona = sector;
    mapa.move(centro, 12);
    cargar();
  }

  Future<void> openHelp({HelpPointDistance? selected}) async {
    if (helpLoading) return;
    if (!helpVisible) {
      setState(() => helpLoading = true);
      try {
        final catalog = await HelpPoints.load();
        if (!mounted) return;
        LatLng? location;
        if (sector != 'Mi ubicación' && !gpsOcupado) {
          try {
            location = await widget.session.ubicacionInicial(renovar: true);
          } catch (_) {
            // The selected sector is still usable when GPS is unavailable.
          }
        }
        if (!mounted) return;
        if (location != null) cambiar('Mi ubicación', location);
        setState(() {
          helpCatalog = catalog;
          helpVisible = true;
          nearbyHelp = widget.session.centroZonal == null
              ? []
              : HelpPoints.near(catalog, centro);
          activityOpen = false;
        });
        if (nearbyHelp.firstOrNull case final nearest?) {
          mapa.move(nearest.point.position, 14);
        }
      } catch (_) {
        if (mounted) feedback(context, 'No se pudo abrir el catálogo de cuarteles.');
        return;
      } finally {
        if (mounted) setState(() => helpLoading = false);
      }
    } else if (activityOpen) {
      setState(() => activityOpen = false);
    }
    if (!mounted) return;
    final route = await showHelpPoints(
      context, nearbyHelp,
      fromGps: sector == 'Mi ubicación',
      selected: selected ?? nearbyHelp.firstOrNull,
    );
    if (!mounted || route == null) return;
    await openHelpRoute(context, widget.session, route);
  }

  Future<void> ubicar({bool inicial = false}) async {
    final turno = peticion;
    setState(() => gpsOcupado = true);
    try {
      final gps = await widget.session.ubicacionInicial(renovar: !inicial);
      if (mounted && turno == peticion) {
        cambiar('Mi ubicación', gps);
      }
    } catch (e) {
      if (mounted && turno == peticion)
        setState(
          () => error =
              'Activa la ubicación o elige una zona para ver sus alertas.',
        );
    } finally {
      if (mounted) setState(() => gpsOcupado = false);
    }
  }

  LatLng? punto(dynamic d, String lat, String lon) {
    if (d[lat] is! num || d[lon] is! num) return null;
    return LatLng((d[lat] as num).toDouble(), (d[lon] as num).toDouble());
  }

  void detalle(dynamic item, bool historico) {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(22, 0, 22, 22),
          children: [
            Text(
              historico ? 'Antecedente histórico' : 'Solicitud de colaboración',
              style: TextStyle(
                color: historico ? Colors.deepOrange : Theme.of(context).colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
            Text(
              historico
                  ? '${item['titulo']}'
                  : '${item['patente']} · ${item['marca']} ${item['modelo']}',
              style: Theme.of(ctx).textTheme.titleLarge,
            ),
            Text(
              historico
                  ? '${item['zona']} · ${item['nombre_fuente']} · ${item['fecha_publicacion']}'
                  : 'Sector aproximado: ${item['zona_publicable']} · ${item['color']}',
            ),
            gap(),
            Text('${historico ? item['resumen'] : item['texto_aprobado']}'),
            if (historico)
              SelectableText('${item['url_fuente']}')
            else
              collaborationAction(ctx, widget.session, item),
            if (!historico &&
                item['es_mi_caso'] != true &&
                !widget.session.canReport)
              const Text('Verifica tu cuenta para aportar.'),
          ],
        ),
      ),
    );
  }

  Marker marca(
    LatLng p,
    IconData icon,
    Color color,
    String texto,
    VoidCallback? tocar, {Color iconColor=Colors.white}
  ) => Marker(
    point: p,
    width: 40,
    height: 40,
    child: Semantics(
      label: texto,
      button: tocar != null,
      child: InkWell(
        onTap: tocar,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: Icon(icon, color: iconColor, size: 19),
        ),
      ),
    ),
  );
  @override
  Widget build(BuildContext context) {
    final circulos = <CircleMarker>[], marcas = <Marker>[];
    final colors = Theme.of(context).colorScheme;
    for (final z in zonas.whereType<Map>().toList().reversed) {
      final p = punto(z, 'latitud', 'longitud');
      if (p == null) continue;
      final radius = z['radio_m'] as num;
      final alta = concentracionAlta(z);
      final color = alta ? zonaAlta : zonaModerada;
      for (var capa = 0; capa < 7; capa++) {
        circulos.add(
          CircleMarker(
            point: p,
            radius: radius * (1 - capa * .11),
            useRadiusInMeter: true,
            color: color.withValues(alpha: .08 + capa * .021),
            borderStrokeWidth: 0,
          ),
        );
      }
      marcas.add(
        marca(
          p,
          Icons.history,
          color,
          '${z['antecedentes']} antecedentes históricos',
          () => detalleZona(z),
        ),
      );
    }
    for (final s in solicitudes) {
      final p = punto(s, 'latitud_sector', 'longitud_sector');
      if (p != null) {
        final radius = (s['radio_m'] as num?)?.toDouble() ?? 800;
        for (final (scale, opacity) in [(1.0,.085),(.76,.045),(.49,.035)]) {
          circulos.add(CircleMarker(point:p,radius:radius*scale,useRadiusInMeter:true,
            color:zonaActiva.withValues(alpha:opacity),borderStrokeWidth:scale == 1 ? 1 : 0,
            borderColor:zonaActiva.withValues(alpha:.35)));
        }
        marcas.add(Marker(point:p,width:50,height:56,alignment:Alignment.topCenter,
          child:Semantics(button:true,label:'Vehículo en búsqueda · ${s['zona_publicable']}',
            child:GestureDetector(onTap:()=>detalle(s,false),behavior:HitTestBehavior.opaque,
              child:SvgPicture.asset(vehicleAsset)))));
      }
    }
    for(final a in notices){
      marcas.add(Marker(point: LatLng(a['lat'],a['lon']),alignment: Alignment.topCenter,
        width: RoadPin.width,height: RoadPin.height,
        child: RoadPin(a,onTap: ()=>showRoadNotices(context,[a]))));
    }
    if (helpVisible) {
      for (final item in nearbyHelp.reversed) {
        final nearest = item == nearbyHelp.first;
        marcas.add(Marker(
          point: item.point.position,
          width: nearest ? 48 : 36,
          height: nearest ? 55 : 42,
          alignment: Alignment.topCenter,
          child: Semantics(
            button: true,
            label: nearest
                ? 'Punto de ayuda más cercano · ${item.point.name}'
                : 'Punto de ayuda · ${item.point.name}',
            child: GestureDetector(
              onTap: () => openHelp(selected: item),
              behavior: HitTestBehavior.opaque,
              child: SvgPicture.asset(helpPointAsset, excludeFromSemantics: true),
            ),
          ),
        ));
      }
    }
    if (sector == 'Mi ubicación') {
      marcas.add(Marker(point:centro,width:42,height:42,
        child:IgnorePointer(child:SvgPicture.asset('assets/navegacion/ubicacion.svg',
          semanticsLabel:'Última ubicación consultada del teléfono'))));
    }
    return Material(
      color: Theme.of(context).colorScheme.surface,
      borderRadius: BorderRadius.circular(22),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: widget.compacto && !activityOpen
                ? 230
                : math.min(760, MediaQuery.sizeOf(context).height * .74),
            child: Stack(
              children: [
                RutaMap(
                  controller: mapa,
                  center: centro,
                  zoom: widget.session.centroZonal == null ? 4 : 12,
                  interactive: !widget.compacto,
                  circles: circulos,
                  markers: marcas,
                ),
                if (widget.compacto && widget.ampliar != null && !helpVisible)
                  Positioned.fill(
                    child: Semantics(
                      button: true,
                      label: 'Ampliar mapa zonal',
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: widget.ampliar,
                      ),
                    ),
                  ),
                if (!widget.compacto)
                  Positioned(top: 10, left: 12, right: 12, child: Material(
                    color:Theme.of(context).colorScheme.surface,
                    elevation:3, borderRadius:BorderRadius.circular(28),
                    child: InkWell(borderRadius:BorderRadius.circular(28),
                      onTap: () async {
                        final dest = await Navigator.push<Destination>(context, MaterialPageRoute(
                          builder: (_) => DestinationSearch(session: widget.session)));
                        if (context.mounted && dest != null) {
                          await Navigator.push<void>(context,MaterialPageRoute(builder: (_) =>
                            PlacesRoutesScreen(session: widget.session, initialDestination:dest)));
                        }
                      },
                      child:const Padding(padding:EdgeInsets.symmetric(horizontal:18,vertical:13),
                        child:Row(children:[Icon(Icons.search_rounded),SizedBox(width:12),
                          Expanded(child:Text('¿A dónde vas?', style:TextStyle(fontSize:17,fontWeight:FontWeight.w600)))])),
                    ),
                  )),
                Positioned(
                  top: widget.compacto ? 10 : 72,
                  left: 10,
                  child: Material(
                    color: navy,
                    borderRadius: BorderRadius.circular(18),
                    child: PopupMenuButton<String>(
                      tooltip: 'Cambiar zona',
                      onSelected: (n) => cambiar(n, ciudades[n]!),
                      itemBuilder: (_) => ciudades.keys
                          .map((n) => PopupMenuItem(value: n, child: Text(n)))
                          .toList(),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 7,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.place,
                              color: Colors.white,
                              size: 16,
                            ),
                            Text(
                              sector,
                              style: const TextStyle(color: Colors.white),
                            ),
                            const Icon(
                              Icons.expand_more,
                              color: Colors.white,
                              size: 16,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 8,
                  top: widget.compacto ? 8 : 68,
                  child: Column(
                    children: [
                      IconButton.filledTonal(
                        onPressed: gpsOcupado ? null : () => ubicar(),
                        icon: const Icon(Icons.my_location),
                        tooltip: 'Centrar en mi GPS',
                      ),
                      IconButton.filledTonal(
                        onPressed: helpLoading ? null : () {
                          if (helpVisible) {
                            setState(() => helpVisible = false);
                          } else {
                            openHelp();
                          }
                        },
                        tooltip: helpVisible
                            ? 'Ocultar puntos de ayuda' : 'Carabineros cerca de mí',
                        icon: helpLoading
                            ? const SizedBox.square(
                                dimension: 20,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : SvgPicture.asset(helpPointAsset, width: 25, height: 27),
                      ),
                    ],
                  ),
                ),
                Positioned(bottom:28,left:12,right:12,child:GlassPanel(child:Column(
                  mainAxisSize:MainAxisSize.min,children:[
                    ListTile(dense:true,leading:Icon(Icons.radar_rounded,color:colors.primary),
                      title:const Text('Actividad en tu zona',style:TextStyle(fontWeight:FontWeight.w700)),
                      trailing: Icon(activityOpen ? Icons.expand_more : Icons.expand_less),
                      onTap:()=>setState(()=>activityOpen=!activityOpen)),
                    if(activityOpen) ConstrainedBox(
                      constraints:BoxConstraints(maxHeight:math.min(310,MediaQuery.sizeOf(context).height*.36)),
                      child:SingleChildScrollView(padding:const EdgeInsets.fromLTRB(14,0,14,10),child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child:Text(sector,style:Theme.of(context).textTheme.titleSmall)),
                    if (widget.ampliar != null)
                      IconButton(
                        onPressed: widget.ampliar,
                        tooltip: 'Ampliar mapa zonal',
                        icon: const Icon(Icons.open_in_full),
                      ),
                    IconButton(
                      onPressed: cargando || gpsOcupado
                          ? null
                          : widget.session.centroZonal == null
                          ? () => ubicar()
                          : cargar,
                      tooltip: 'Actualizar zona',
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                if (cargando || error != null)
                  Text(cargando ? 'Consultando el sector…' : error!)
                else ...[
                  const SizedBox(height: 8),
                  Wrap(spacing:8,runSpacing:8,children:[
                    _ActivityCount(icon:Icons.directions_car_outlined,count:solicitudes.length,
                      label:solicitudes.length == 1 ? 'vehículo' : 'vehículos'),
                    _ActivityCount(icon:Icons.layers_outlined,count:zonas.length,
                      label:zonas.length == 1 ? 'zona histórica' : 'zonas históricas'),
                    if (notices.isNotEmpty)
                      _ActivityCount(icon:Icons.warning_amber_rounded,count:notices.length,
                        label:notices.length == 1 ? 'aviso vial' : 'avisos viales'),
                  ]),
                  const SizedBox(height: 8),
                  Text('Radio de consulta · 30 km',style: Theme.of(context).textTheme.labelMedium),
                ],
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: SvgPicture.asset(helpPointAsset, width: 30, height: 35),
                  title: const Text('Carabineros cerca de mí'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: helpLoading ? null : () => openHelp(),
                ),
                if (!cargando &&
                    error == null &&
                    widget.session.centroZonal != null &&
                    solicitudes.isEmpty &&
                    zonas.isEmpty && notices.isEmpty)
                  const Text(
                    'Sin alertas vigentes ni antecedentes revisados en este radio.',
                  ),
                if (escenarioDemo)
                  const Text(
                    'ENSAYO · zonas y antecedentes ficticios',
                    style: TextStyle(fontWeight: FontWeight.bold),
                  ),
                if (zonas.isNotEmpty || solicitudes.isNotEmpty)
                  const LeyendaZonas(),
                if (!widget.compacto)
                  Text(
                    'Toca un vehículo para ver su solicitud. El marcador indica el sector aproximado. Las zonas de color reúnen antecedentes revisados del último año.',
                    style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
                  ),
                if (!widget.compacto && (zonas.isNotEmpty || solicitudes.isNotEmpty))
                  TextButton.icon(
                    icon: const Icon(Icons.zoom_out_map),
                    label: const Text('Ver todos los sectores del radio'),
                    onPressed: () {
                      final puntos = <LatLng>[centro,
                        for (final z in zonas)
                          if (punto(z,'latitud','longitud') case final LatLng p) p,
                        for (final s in solicitudes)
                          if (punto(s,'latitud_sector','longitud_sector') case final LatLng p) p,
                      ];
                      mapa.fitCamera(CameraFit.bounds(bounds: LatLngBounds.fromPoints(puntos), padding: const EdgeInsets.all(48), maxZoom: 13));
                    },
                  ),
                ...[
                  OutlinedButton.icon(
                    onPressed: () =>
                        cambiar('Zona seleccionada', mapa.camera.center),
                    icon: const Icon(Icons.travel_explore),
                    label: const Text('Consultar el centro del mapa'),
                  ),
                  for (final h in historia)
                    ListTile(
                      leading: const Icon(Icons.history, color: zonaModerada),
                      title: Text('${h['titulo']}'),
                      subtitle: Text(
                        '${h['zona']} · ${h['fecha_publicacion']}',
                      ),
                      onTap: () => detalle(h, true),
                    ),
                  for (final s in solicitudes)
                    ListTile(
                      leading: const Icon(Icons.directions_car),
                      title: Text('${s['patente']} · ${s['modelo']}'),
                      subtitle: Text('${s['zona_publicable']}'),
                      onTap: () => detalle(s, false),
                    ),
                ],
              ],
                    ))),
                  ]))),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ActivityCount extends StatelessWidget {
  final IconData icon;
  final int count;
  final String label;
  const _ActivityCount({required this.icon,required this.count,required this.label});
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return DecoratedBox(decoration:BoxDecoration(color:colors.surfaceContainerHigh,
      borderRadius:BorderRadius.circular(12)),
      child:Padding(padding:const EdgeInsets.symmetric(vertical:7,horizontal:10),
        child:Row(mainAxisSize:MainAxisSize.min,children:[
          Icon(icon,size:17,color:colors.primary),const SizedBox(width:6),
          Flexible(child:Text('$count $label',style:Theme.of(context).textTheme.labelLarge)),
        ])));
  }
}
