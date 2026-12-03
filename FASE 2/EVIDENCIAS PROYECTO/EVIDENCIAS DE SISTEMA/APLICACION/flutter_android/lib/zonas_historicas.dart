import 'package:flutter/material.dart';
import 'dart:ui' as ui;
import 'package:flutter_svg/flutter_svg.dart';
import 'package:maplibre_gl/maplibre_gl.dart' as m;

const vehicleAsset = 'assets/navegacion/vehiculo_buscado.svg';

Map<String,dynamic> vehicleFeatures(List zones) => {
  'type':'FeatureCollection',
  'features':[
    for (final z in zones.whereType<Map>())
      if (z['origen']=='alerta' && z['latitud'] is num && z['longitud'] is num)
        {'type':'Feature', 'properties': <String,dynamic>{},
         'geometry':{'type':'Point','coordinates':[z['longitud'],z['latitud']]}}
  ]
};

Future<void> addVehicleLayer(m.MapLibreMapController map, List zones) async {
  final asset = await vg.loadPicture(const SvgAssetLoader(vehicleAsset), null);
  final recorder = ui.PictureRecorder();
  final canvas = ui.Canvas(recorder)..scale(2);
  canvas.drawPicture(asset.picture);
  final picture = recorder.endRecording();
  final image = await picture.toImage(112,128);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  picture.dispose();
  asset.picture.dispose();
  await map.addImage('vehiculo-buscado', bytes!.buffer.asUint8List(),false,2);
  await map.addGeoJsonSource('vehiculos-activos', vehicleFeatures(zones));
  await map.addSymbolLayer('vehiculos-activos','pines-vehiculos',
    const m.SymbolLayerProperties(iconImage:'vehiculo-buscado',iconSize:.85,
        iconAnchor:'bottom',iconAllowOverlap:true));
}

const zonaActiva = Color(0xffdc2451);
const zonaModerada = Color(0xffff9b42);
const zonaAlta = Color(0xffff465d);

bool concentracionAlta(Map zona) =>
    zona['nivel'] == 'alta' ||
    (zona['nivel'] == null && ((zona['antecedentes'] as num?) ?? 0) >= 4);

class LeyendaZonas extends StatelessWidget {
  const LeyendaZonas({super.key});

  @override
  Widget build(BuildContext context) => const Wrap(
    spacing: 16,
    runSpacing: 6,
    children: [
      _Nivel(zonaModerada, '1–3 antecedentes'),
      _Nivel(zonaAlta, '4 o más antecedentes'),
      Row(mainAxisSize: MainAxisSize.min,children:[
        _VehicleLegendIcon(), SizedBox(width: 4), Text('Vehículo en búsqueda')]),
    ],
  );
}

class _VehicleLegendIcon extends StatelessWidget {
  const _VehicleLegendIcon();
  @override
  Widget build(BuildContext context) => SvgPicture.asset(vehicleAsset,width:19,height:22);
}

class _Nivel extends StatelessWidget {
  final Color color;
  final String texto;
  const _Nivel(this.color, this.texto);

  @override
  Widget build(BuildContext context) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Icon(Icons.circle, color: color, size: 10),
      const SizedBox(width: 6),
      Text(texto, style: Theme.of(context).textTheme.labelMedium),
    ],
  );
}
