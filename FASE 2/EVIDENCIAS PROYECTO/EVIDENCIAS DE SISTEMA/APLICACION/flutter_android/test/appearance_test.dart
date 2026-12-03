import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rutaalerta_movil/api.dart';
import 'package:rutaalerta_movil/main.dart';
import 'package:rutaalerta_movil/session.dart';
import 'package:rutaalerta_movil/ui.dart';
import 'package:rutaalerta_movil/zonas_historicas.dart';

void main() {
  testWidgets('Cambiar el tema actualiza la app y conserva la elección al reabrir', (t) async {
    bool light = false;
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(appearanceChannel, (call) async {
      if (call.method == 'save') light = call.arguments as bool;
      return call.method == 'light' ? light : null;
    });
    addTearDown(() {
      messenger.setMockMethodCallHandler(appearanceChannel,null);
      appearance.value = ThemeMode.dark;
    });
    await restoreAppearance();
    await t.pumpWidget(RutaAlertaApp(session:Session(RutaApi())));
    await t.tap(find.byTooltip('Activar modo claro'));
    await t.pumpAndSettle();
    expect(light,isTrue);
    expect(mapStyle(t.element(find.byType(ThemeSwitch))), 'assets/mapa_claro.json');
    appearance.value = ThemeMode.dark;
    await restoreAppearance();
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Activar modo oscuro'));
    await t.pumpAndSettle();
    expect(light,isFalse);
    expect(mapStyle(t.element(find.byType(ThemeSwitch))), 'assets/mapa_azul.json');
  });

  test('El marcador de búsqueda usa el centro público y excluye históricos', () {
    final features = vehicleFeatures([
      {'origen':'alerta','latitud':-36.82,'longitud':-73.04},
      {'latitud':-36.8,'longitud':-73.02,'nivel':'alta'},
      {'origen':'alerta','longitud':-73.1},
    ])['features'] as List;
    expect(features.single['geometry'],{'type':'Point','coordinates':[-73.04,-36.82]});
  });
}
