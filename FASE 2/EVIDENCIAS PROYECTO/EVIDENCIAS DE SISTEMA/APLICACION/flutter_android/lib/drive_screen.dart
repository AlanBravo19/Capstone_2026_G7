import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
import 'package:geolocator/geolocator.dart' as geo;
import 'package:latlong2/latlong.dart' as geo_point;
import 'package:maplibre_gl/maplibre_gl.dart' as m;

import 'route_progress.dart';
import 'drive_pose.dart';
import 'drive_zone.dart';
import 'drive_notice_overlay.dart';
import 'trip.dart';
import 'ui.dart' show feedback, mapStyle;
import 'session.dart';
import 'help_points.dart';
import 'road_alert.dart';
import 'zonas_historicas.dart';

const _navy = Color(0xff102438);
const _mint = Color(0xff78efd6);

class DriveScreen extends StatefulWidget {
  final Map<String, dynamic> route;
  final List zones;
  final String destination;
  final Session? session;
  final Future<Map<String, dynamic>> Function(m.LatLng)? reroute;
  final bool replay;
  final bool simulatedZones;
  final Stream<m.UserLocation>? locations;
  const DriveScreen({
    super.key,
    required this.route,
    required this.zones,
    required this.destination,
    this.session,
    this.reroute,
    this.replay = false,
    this.simulatedZones = false,
    this.locations,
  });
  @override
  State<DriveScreen> createState() => _DriveState();
}

class _DriveState extends State<DriveScreen> with WidgetsBindingObserver {
  late var route = widget.route;
  late var zones = widget.zones;
  late var simulatedZones = widget.simulatedZones;
  late var track = RouteTrack(route['geometria']['coordinates'] as List);
  DateTime? offSince, nextAttempt;
  int deviation = 0;
  bool calculating = false, retryPending = false;
  bool drawing = false, zonesDirty = false;
  double drawnAlong = double.negativeInfinity;
  m.MapLibreMapController? map;
  m.LatLng? point;
  bool ready = false,
      gps = false,
      foreground = true,
      flat = false,
      follow = true,
      playing = false,
      off = false,
      arrived = false;
  RoadFeed? roadFeed;
  List<Map<String,dynamic>> notices = [];
  RoadCenter? get roadCenter {
    final p=point;
    final t=lastFix;
    if (!gps || !foreground || p==null || status.isNotEmpty || t==null ||
        DateTime.now().difference(t)>const Duration(seconds:20)) return null;
    return (lat:p.latitude,lon:p.longitude);
  }
  Future<void> reportRoad() async {
    final session=widget.session;
    if(session==null || widget.replay) return;
    final at=roadCenter;
    if(at==null || !session.canReport){
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content:Text(
        at==null?'Espera una señal GPS precisa para ubicar el aviso.':'Verifica tu cuenta para enviar avisos.')));
      return;
    }
    final observed=DateTime.now().toUtc();
    final sent=await showModalBottomSheet<bool>(context:context,showDragHandle:true,isScrollControlled:true,
      builder:(_)=>RoadReportSheet(session:session,at:at,observed:observed));
    if(mounted && sent==true) {
      roadFeed?.refresh();
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Tu aviso ya está en el mapa del sector.')));
    }
  }

  final cameraChanges = ValueNotifier<int>(0);
  void cameraMoved(){
    if(mounted && notices.isNotEmpty)cameraChanges.value++;
  }
  Future<void> chooseNotice() async {
    final selected=await showRoadNotices(context,notices,selectOnMap:true);
    if(!mounted || selected==null)return;
    final current=notices.where((r)=>r['id_aviso']==selected['id_aviso']).firstOrNull;
    final c=map;
    if(current==null || !DateTime.parse(current['vence_en']).isAfter(DateTime.now())){
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Este aviso ya venció.')));
      return;
    }
    if(c==null)return;
    setState(()=>follow=false);
    try{
      await c.updateMyLocationTrackingMode(m.MyLocationTrackingMode.none);
      if(!mounted || c!=map)return;
      await c.animateCamera(m.CameraUpdate.newCameraPosition(m.CameraPosition(
        target:m.LatLng((current['lat'] as num).toDouble(),(current['lon'] as num).toDouble()),
        zoom:16,tilt:flat?0:55,bearing:heading)));
      cameraMoved();
    } catch(_){
      if(mounted)ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('No se pudo centrar el aviso. Vuelve a intentarlo.')));
    }
  }
  Timer? ticker, expiry;
  DateTime? lastFix;
  bool sendingFix = false;
  m.LatLng? movementOrigin;
  bool moving = false, zooming = false, driveZoomApplied = false;
  int touchEpoch = 0, zoomEpoch = 0;
  static const overviewZoom = 16.65, drivingZoom = 17.65;

  Future<void> frameMovingVehicle() async {
    final c = map;
    if (!mounted || c == null || !ready || !follow || !showArrow || !moving ||
        zooming || driveZoomApplied) return;
    final epoch = zoomEpoch = touchEpoch;
    zooming = true;
    driveZoomApplied = true;
    try {
      final completed = await c.animateCamera(m.CameraUpdate.zoomTo(drivingZoom),
          duration: const Duration(milliseconds: 850));
      if (!mounted || c != map || !follow || !showArrow || epoch != touchEpoch) return;
      if (completed == false) driveZoomApplied = false;
      await positionCamera();
    } catch (_) {
      driveZoomApplied = false;
    } finally {
      zooming = false;
    }
  }
  bool get showArrow => foreground && (widget.replay || gps);
  m.MyLocationTrackingMode get tracking => flat
      ? m.MyLocationTrackingMode.tracking
      : m.MyLocationTrackingMode.trackingGps;

  String status = 'Buscando señal GPS', mapError = '';
  double along = 0, heading = 0;
  late DrivePose pose;
  StreamSubscription<m.UserLocation>? gpsStream;
  double displayAccuracy = 3, displaySpeed = 0;

  void startGps() {
    if (gpsStream != null || widget.replay) return;
    final stream = widget.locations ?? geo.Geolocator.getPositionStream(
      locationSettings: geo.AndroidSettings(accuracy: geo.LocationAccuracy.bestForNavigation,
          intervalDuration: const Duration(seconds:1),distanceFilter:0),
    ).map((p) => m.UserLocation(position:m.LatLng(p.latitude,p.longitude), timestamp:p.timestamp,
        horizontalAccuracy:p.accuracy,verticalAccuracy:null, altitude:p.altitude,
        speed:p.speed,bearing:null,heading:null));
    gpsStream = stream.listen(fix,onError:(Object _) {
      if (mounted) setState(() => status='Ubicación no disponible');
    },onDone:(){gpsStream=null;});
  }

  void stopGps() {
    gpsStream?.cancel();
    gpsStream = null;
  }
  double get length => (route['distancia_m'] as num).toDouble();
  double get fraction => (along / track.metres.last).clamp(0, 1);
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    heading = track.locate(track.points.first).bearing;
    pose = DrivePose(heading);
    if (widget.replay) {
      point = track.points.first;
      status = '';
    } else {
      if(widget.session case final session?) {
        roadFeed=RoadFeed(session,()=>roadCenter,(rows){
          if(!mounted)return;
          setState(()=>notices=rows);

        });
      }
      WidgetsBinding.instance.addPostFrameCallback((_) => permission());
    }
  }

  Future<void> permission({bool request = true}) async {
    try {
      final ok =
          await TripService.channel.invokeMethod<bool>(
            request ? 'requestMapLocation' : 'mapLocationAllowed',
          ) ??
          false;
      if (mounted && foreground) {
        setState(() {
          gps = ok;
          status = ok
              ? 'Buscando señal GPS'
              : 'Permite el GPS para seguir tu posición';
        });
        if (ok) startGps();
      }
    } catch (_) {
      if (mounted)
        setState(() {
          gps = false;
          status = 'Ubicación no disponible';
        });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) {
    foreground = s == AppLifecycleState.resumed;
    if (!foreground) {
      deviation++;
      offSince = nextAttempt = null;
      unawaited(zoneVoice('driveZoneSilence'));
      ticker?.cancel();
      expiry?.cancel();
      playing = false;
      if (!widget.replay) {
        stopGps();
        pose = DrivePose(heading);
        movementOrigin = null;
        lastFix = null;
        gps = false;
        status = 'Buscando señal GPS';
      }
    } else if (!widget.replay) {
      permission(request: false);
    }
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    stopGps();
    roadFeed?.dispose();
    cameraChanges.dispose();
    ticker?.cancel();
    expiry?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    unawaited(zoneVoice('driveZoneSilence'));
    super.dispose();
  }

  final visit = DriveZoneVisit();
  void checkZone(m.LatLng position) {
    if (visit.update(zones, position, DateTime.now())) {
      unawaited(zoneVoice('driveZoneEntered'));
    }
  }

  Future<void> zoneVoice(String method) async {
    try {
      await TripService.channel.invokeMethod<void>(method, {
        'replay': widget.replay,
        'ensayo': simulatedZones,
      });
    } catch (_) {
      // Devices without audio still display the in-map warning.
    }
  }

  void fix(m.UserLocation u) {
    if (!gps || !foreground || widget.replay || !mounted) return;
    final age = DateTime.now().difference(u.timestamp);
    if (age.inSeconds > 20 ||
        age.inSeconds < -5 ||
        (lastFix != null && !u.timestamp.isAfter(lastFix!)))
      return;
    final accuracy = u.horizontalAccuracy;
    if (accuracy == null || !accuracy.isFinite || accuracy <= 0 || accuracy > 50) {
      offSince = null;
      setState(() => status = 'Señal GPS imprecisa');
      return;
    }
    final first = roadCenter == null;
    if (first) offSince = null;
    lastFix = u.timestamp;
    expiry?.cancel();
    expiry = Timer(const Duration(seconds: 20) - age, () {
      if (mounted) setState(() => status = 'Esperando señal GPS');
    });
    checkZone(u.position);
    advance(u.position, u.timestamp, accuracy);
    final snapped = track.pointAt(along);
    final onStreet = !off && RouteTrack.distance(snapped,u.position) <= math.min(18,accuracy+5);
    pose.update(u.position,onStreet ? snapped : u.position,accuracy,u.speed,
        routeBearing:onStreet ? track.courseAt(along) : null);
    heading = pose.bearing;
    displayAccuracy = accuracy;
    displaySpeed = pose.moving ? math.max(0, u.speed ?? 0) : 0;
    unawaited(drawLocation());
    movementOrigin ??= u.position;
    if (!moving && ((u.speed ?? 0) >= 2 ||
        RouteTrack.distance(movementOrigin!, u.position) >= math.max(14, u.horizontalAccuracy! * 1.8))) {
      moving = true;
    }
    unawaited(frameMovingVehicle());
    if(first) roadFeed?.refresh();
  }

  void advance(m.LatLng p, DateTime time, double accuracy) {
    final hit = track.locate(p, previous: point == null ? null : along);
    final tolerance = (accuracy * 1.5).clamp(25.0, 65.0);
    final outside = hit.offset > tolerance || hit.along < along - 70;
    if (!outside) {
      if (off) deviation++;
      offSince = nextAttempt = null;
      retryPending = false;
    } else {
      offSince ??= time;
    }
    setState(() {
      point = p;
      off = outside;
      status = '';
      if (!off) {
        along = math.max(along, hit.along);
      }
      arrived =
          !off &&
          track.metres.last - along < 25 &&
          RouteTrack.distance(p, track.points.last) < 25;
    });
    unawaited(drawProgress());
    if (off && offSince != null && time.difference(offSince!) >= const Duration(seconds: 3) &&
        (nextAttempt == null || !time.isBefore(nextAttempt!)) && !calculating) {
      unawaited(recalculate(p));
    }
    if (arrived) {
      ticker?.cancel();
      playing = false;
    }
  }

  Future<void> recalculate(m.LatLng origin) async {
    final request = widget.reroute;
    if (request == null || widget.replay) return;
    final id = deviation;
    setState(() { calculating = true; retryPending = false; });
    try {
      final result = await request(origin);
      if (!mounted || id != deviation || !off || !foreground || roadCenter == null) return;
      final replacement = Map<String, dynamic>.from((result['rutas'] as List).first as Map);
      final newTrack = RouteTrack(replacement['geometria']['coordinates'] as List);
      final current = newTrack.locate(point!);
      if (current.offset > 65) throw const FormatException('Ruta desactualizada');
      setState(() {
        route = replacement;
        track = newTrack;
        zones = result['zonas'] as List? ?? [];
        simulatedZones = result['simulacion'] == true;
        along = current.along;
        off = false;
        arrived = track.metres.last - along < 25 && RouteTrack.distance(point!, track.points.last) < 25;
        offSince = nextAttempt = null;
        zonesDirty = true;
        drawnAlong = double.negativeInfinity;
      });
      checkZone(point!);
      unawaited(drawProgress());
    } catch (_) {
      if (mounted && id == deviation && off) {
        retryPending = true;
        nextAttempt = DateTime.now().add(const Duration(seconds: 15));
      }
    } finally {
      if (mounted) setState(() => calculating = false);
    }
  }

  Future<void> positionCamera() async {
    final c = map;
    if (c == null || !ready || !showArrow) return;
    try {
      await c.updateMyLocationTrackingMode(tracking);
      await c.setTrackingCameraOptions(
        tilt: flat ? 0 : 55,
        duration: const Duration(milliseconds: 450),
      );
    } catch (_) {
      // Can be interrupted by a gesture or if the native map is leaving.
    }
  }

  Future<void> drawLocation() async {
    final c = map;
    final target = widget.replay ? track.pointAt(along) : pose.position;
    if (!ready || c == null || target == null || !foreground || sendingFix) return;
    sendingFix = true;
    try {
      await c.updateManualLocation(
        m.ManualLocationUpdate(
          target: target,
          bearing: ((widget.replay ? track.courseAt(along) : pose.bearing) + 360) % 360,
          horizontalAccuracy: widget.replay ? 3 : displayAccuracy,
          speed: widget.replay ? (playing ? 15 : 0) : displaySpeed,
        ),
      );
    } catch (_) {
      // Surface teardown or suspension; the next frame uses the latest point.
    } finally {
      sendingFix = false;
    }
  }

  Map<String, dynamic> feature(m.LatLng p) => {
    'type': 'Feature',
    'properties': <String, dynamic>{},
    'geometry': {
      'type': 'Point',
      'coordinates': [p.longitude, p.latitude],
    },
  };
  Map<String,dynamic> get zoneFeatures => {
          'type': 'FeatureCollection',
          'features': [
            for (final z in zones)
              if (z['geometria'] != null)
                {
                  'type': 'Feature',
                  'properties': {
                    'opacity': z['origen']=='alerta' ? .13 : .38,
                    'tone': z['origen']=='alerta' ? '#da4565' : concentracionAlta(z)
                        ? '#fc535c'
                        : '#ff9952',
                  },
                  'geometry': z['geometria'],
                },
          ],
        };

  double get visibleStart => arrived ? track.metres.last : along;
  Map<String,dynamic> remainingLine(double from) {
    final coords = track.remainingCoordinates(from);
    return {
      'type':'FeatureCollection',
      'features':[if (coords.isNotEmpty) {
        'type':'Feature','properties':<String,dynamic>{},
        'geometry':{'type':'LineString','coordinates':coords}
      }]
    };
  }

  Future<void> drawProgress() async {
    final c = map;
    if (!ready || c == null || drawing) return;
    drawing = true;
    try {
      while (mounted && ready && map == c) {
        if (zonesDirty) {
          zonesDirty = false;
          await c.setGeoJsonSource('drive-zones', zoneFeatures);
          await c.setGeoJsonSource('vehiculos-activos', vehicleFeatures(zones));
          await c.setGeoJsonSource('drive-end', feature(track.points.last));
        }
        final start = visibleStart;
        if ((start - drawnAlong).abs() < (arrived ? 0.001 : 3)) break;
        drawnAlong = start;
        await c.setGeoJsonSource('drive-route', remainingLine(start));
      }
    } catch (_) {
      drawnAlong = double.negativeInfinity;
      zonesDirty = true;
    } finally { drawing = false; }
  }

  Future<void> style() async {
    final c = map;
    if (c == null) return;
    ready = false;
    try {
        await c.addGeoJsonSource('drive-zones', zoneFeatures);
        await c.addFillLayer(
          'drive-zones',
          'drive-zones-fill',
          const m.FillLayerProperties(
            fillOpacity: ['get','opacity'],
            fillColor: ['get', 'tone'],
          ),
        );
      await c.addGeoJsonSource('drive-route', remainingLine(visibleStart));
      await c.addLineLayer(
        'drive-route',
        'drive-casing',
        const m.LineLayerProperties(
          lineColor: '#0c4459',
          lineWidth: 13,
          lineCap: 'round',
          lineJoin: 'round',
        ),
      );
      await c.addLineLayer(
        'drive-route',
        'drive-line',
        const m.LineLayerProperties(
          lineColor: '#63eedc',
          lineWidth: 7,
          lineCap: 'round',
          lineJoin: 'round',
        ),
      );
      await c.addGeoJsonSource('drive-end', feature(track.points.last));
      await addVehicleLayer(c, zones);
      await c.addCircleLayer(
        'drive-end',
        'drive-end-mark',
        const m.CircleLayerProperties(
          circleColor: '#ffffff',
          circleRadius: 7,
          circleStrokeColor: '#154961',
          circleStrokeWidth: 3,
        ),
      );
      if (mounted) {
        drawnAlong = double.negativeInfinity;
        zonesDirty = true;
        setState(() => ready = true);
        await drawProgress();
        cameraMoved();
        await drawLocation();
        await positionCamera();
      }
    } catch (_) {
      if (mounted) setState(() => mapError = 'No se pudo dibujar el recorrido');
    }
  }

  void playback() {
    if (playing) {
      unawaited(zoneVoice('driveZoneSilence'));
      ticker?.cancel();
      setState(() => playing = false);
      return;
    }
    if (arrived) along = 0;
    final start = along;
    final clock = Stopwatch()..start();
    int lastHud = -500;
    setState(() {
      playing = true;
      arrived = false;
    });
    ticker = Timer.periodic(const Duration(milliseconds: 80), (timer) {
      // Native location tracking interpolates between these timestamped fixes.
      final ms = clock.elapsedMilliseconds;
      along = math.min(track.metres.last, start + ms * 0.015);
      point = track.pointAt(along);
      checkZone(point!);
      final finished = along >= track.metres.last;
      if (finished) {
        timer.cancel();
        playing = false;
        arrived = true;
      }
      unawaited(drawLocation());
      if (finished || ms - lastHud >= 250) {
        if (ms >= 850) moving = true;
        unawaited(frameMovingVehicle());
        unawaited(drawProgress());
        lastHud = ms;
        setState(() {});
      }
    });
  }

  ({String title, String subtitle, IconData icon}) instruction() {
    if (mapError.isNotEmpty)
      return (
        title: 'Mapa no disponible',
        subtitle: 'Vuelve al planificador para reintentar',
        icon: Icons.map_outlined,
      );
    if (status.isNotEmpty)
      return (
        title: status,
        subtitle: widget.destination,
        icon: Icons.gps_not_fixed,
      );
    if (off)
      return (
        title: calculating ? 'Recalculando ruta' : retryPending ? 'Reintentando la ruta' : 'Comprobando desvío',
        subtitle: widget.destination,
        icon: Icons.alt_route,
      );
    if (arrived)
      return (
        title: 'Llegaste al destino',
        subtitle: widget.destination,
        icon: Icons.flag_rounded,
      );
    final steps = route['indicaciones'] as List? ?? [];
    final step = steps
        .cast<Map>()
        .where((s) => (s['desde_m'] as num) > length * fraction + 4)
        .firstOrNull;
    if (step == null)
      return (
        title: 'Sigue el trazado',
        subtitle: widget.destination,
        icon: Icons.straight,
      );
    final delta = (step['desde_m'] as num) - length * fraction;
    final way = step['sentido'] as String? ?? '';
    final street = (step['calle'] as String? ?? '').trim();
    final round = [
      'roundabout',
      'rotary',
      'roundabout turn',
    ].contains(step['tipo']);
    final end = step['tipo'] == 'arrive';
    final action = end
        ? 'Destino'
        : round
        ? (step['salida'] != null
              ? 'Rotonda · salida ${step['salida']}'
              : 'Entra a la rotonda')
        : way == 'uturn'
        ? 'Vuelta en U'
        : way.contains('left')
        ? 'A la izquierda'
        : way.contains('right')
        ? 'A la derecha'
        : 'Continúa';
    return (
      title: '${distanceLabel(delta.toDouble())} · $action',
      subtitle: street.isEmpty ? widget.destination : street,
      icon: end
          ? Icons.flag
          : round
          ? Icons.roundabout_right
          : way == 'uturn'
          ? Icons.u_turn_left
          : way.contains('left')
          ? Icons.turn_left
          : way.contains('right')
          ? Icons.turn_right
          : Icons.straight,
    );
  }

  Future<void> chooseHelpPoint() async {
    final session = widget.session;
    if (session == null) return;
    final origin = point;
    final fixTime = lastFix;
    if (origin == null || fixTime == null ||
        DateTime.now().difference(fixTime) > const Duration(seconds: 20)) {
      feedback(context, 'Esperando ubicación para buscar cuarteles cercanos.');
      return;
    }
    final List<HelpPoint> catalog;
    try {
      catalog = await HelpPoints.load();
    } catch (_) {
      if (mounted) feedback(context, 'No se pudo abrir el catálogo de cuarteles.');
      return;
    }
    if (!mounted) return;
    final nearby = HelpPoints.near(
      catalog, geo_point.LatLng(origin.latitude, origin.longitude),
    );
    final selected = await showHelpPoints(
      context, nearby, fromGps: true, selected: nearby.firstOrNull,
    );
    if (!mounted || selected == null) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('¿Cambiar destino?'),
        content: Text('Finalizarás el recorrido actual para ir a ${selected.point.name}.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: const Text('Seguir mi trayecto'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: const Text('Cambiar destino'),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await openHelpRoute(context, session, selected, replace: true);
  }

  Widget control(IconData icon, String label, VoidCallback onTap) => Material(
    color: _navy,
    borderRadius: BorderRadius.circular(15),
    child: IconButton(
      color: Colors.white,
      tooltip: label,
      icon: Icon(icon),
      onPressed: onTap,
    ),
  );
  @override
  Widget build(BuildContext context) {
    final guide = instruction();
    final eta = (((route['duracion_s'] as num) * (1 - fraction)) / 60)
        .ceil();
    return Scaffold(
      backgroundColor: _navy,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Listener(onPointerDown: (_) => touchEpoch++, child: m.MapLibreMap(
                      styleString: mapStyle(context),
                      initialCameraPosition: m.CameraPosition(
                        target: track.points.first,
                        zoom: overviewZoom,
                        tilt: 55,
                        bearing: heading,
                      ),
                      compassEnabled: false,
                      locationSource: const m.ManualLocationSource(),
                      myLocationEnabled: showArrow,
                      myLocationRenderMode: showArrow
                          ? m.MyLocationRenderMode.gps
                          : m.MyLocationRenderMode.normal,
                      myLocationStyle: const m.MyLocationStyle(
                        accuracyCircleEnabled: false,
                        pulseEnabled: false,
                      ),
                      myLocationTrackingMode: showArrow && follow
                          ? tracking
                          : m.MyLocationTrackingMode.none,
                      onMapCreated: (c) { if(mounted)setState(()=>map=c); },
                      trackCameraPosition:notices.isNotEmpty,
                      onCameraMove:(_)=>cameraMoved(),
                      onCameraIdle:cameraMoved,
                      onStyleLoadedCallback: style,
                      onCameraTrackingDismissed: () {
                        if (mounted && showArrow && follow && (!zooming || touchEpoch != zoomEpoch))
                          setState(() => follow = false);
                      },
                    )),
                  ),
                  if(map!=null && notices.isNotEmpty)
                    Positioned.fill(child:DriveNoticeOverlay(key:ObjectKey(map),notices:notices,camera:cameraChanges,
                      project:map!.toScreenLocationBatch,onTap:(row)=>showRoadNotices(context,[row]))),
                  if (widget.replay && ready && follow)
                    Center(
                      child: IgnorePointer(
                        child: Transform.rotate(
                          angle: flat
                              ? track.courseAt(along) * math.pi / 180
                              : 0,
                          child: SvgPicture.asset('assets/navegacion/rumbo.svg',
                              width: 58, height: 58, excludeFromSemantics: true),
                        ),
                      ),
                    ),
                  Positioned(
                    top: 14,
                    left: 14,
                    right: 14,
                    child: Material(
                      color: _navy,
                      elevation: 5,
                      borderRadius: BorderRadius.circular(22),
                      child: Padding(
                        padding: const EdgeInsets.all(17),
                        child: Row(
                          children: [
                            DecoratedBox(
                              decoration: BoxDecoration(
                                color: _mint,
                                borderRadius: BorderRadius.circular(14),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(9),
                                child: Icon(guide.icon, color: _navy, size: 33),
                              ),
                            ),
                            const SizedBox(width: 13),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    guide.title,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontWeight: FontWeight.w800,
                                      fontSize: 20,
                                    ),
                                    maxLines: 2,
                                  ),
                                  Text(
                                    guide.subtitle,
                                    style: const TextStyle(
                                      color: Color(0xffafc5d4),
                                      fontSize: 14,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  if(roadFeed!=null) Positioned(left:14,bottom:36,child:Column(
                    crossAxisAlignment:CrossAxisAlignment.start,children:[
                      if(notices.isNotEmpty) ActionChip(label:Text('Avisos cercanos · ${notices.length}'),
                        onPressed:chooseNotice),
                      FilledButton.icon(onPressed:reportRoad,icon:const Icon(Icons.add_alert_outlined),
                        label:const Text('Avisar')),
                    ])),
                  Positioned(
                    right: 14,
                    bottom: 36,
                    child: Column(
                      children: [
                        if (!widget.replay && widget.session != null) ...[
                          Material(
                            color: _navy,
                            shape: const CircleBorder(),
                            child: IconButton(
                              tooltip: 'Carabineros cerca de mí',
                              onPressed: chooseHelpPoint,
                              icon: SvgPicture.asset(helpPointAsset, width: 25, height: 28),
                            ),
                          ),
                          const SizedBox(height: 7),
                        ],
                        control(
                          flat ? Icons.view_in_ar : Icons.layers_outlined,
                          flat ? 'Activar perspectiva 3D' : 'Ver en 2D',
                          () {
                            setState(() {
                              flat = !flat;
                              follow = true;
                            });
                            positionCamera();
                          },
                        ),
                        const SizedBox(height: 7),
                        control(Icons.my_location, 'Centrar recorrido', () async {
                          setState(() => follow = true);
                          driveZoomApplied = false;
                          if (!widget.replay && !gps) {
                            await permission();
                          } else {
                            await positionCamera();
                            await frameMovingVehicle();
                          }
                        }),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (visit.inside && status.isEmpty)
              Semantics(
                liveRegion: true,
                child: Container(
                  color: const Color(0xff682432),
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 20,
                    vertical: 10,
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.warning_amber_rounded,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          simulatedZones
                              ? 'Zona histórica de ejemplo · Mantén la atención en la vía'
                              : 'Zona con antecedentes históricos · Mantén la atención en la vía',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.replay
                                  ? 'VISTA PREVIA  ·  CONCEPCIÓN'
                                  : 'RUTA A  ·  ${widget.destination}',
                              style: const TextStyle(
                                color: _mint,
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 1.1,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              off
                                  ? 'Fuera de ruta'
                                  : '${arrived ? 0 : math.max(1, eta)} min  ·  ${distanceLabel(length * (1 - fraction))}',
                              style: const TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w800,
                                fontSize: 25,
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (widget.replay)
                        IconButton.filled(
                          tooltip: playing
                              ? 'Pausar recorrido'
                              : 'Reproducir recorrido',
                          icon: Icon(playing ? Icons.pause : Icons.play_arrow),
                          onPressed: ready ? playback : null,
                        )
                      else
                        TextButton(
                          onPressed: () => Navigator.pop(context),
                          child: Text(
                            'Finalizar',
                            style: const TextStyle(color: Colors.white),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 11),
                  LinearProgressIndicator(
                    value: fraction,
                    color: _mint,
                    backgroundColor: const Color(0xff344e62),
                    minHeight: 4,
                    borderRadius: BorderRadius.circular(3),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
