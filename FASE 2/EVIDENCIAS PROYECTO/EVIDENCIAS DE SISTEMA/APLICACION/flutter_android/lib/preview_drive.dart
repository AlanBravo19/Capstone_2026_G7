import 'package:flutter/material.dart';

import 'drive_example.dart';
import 'ui.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final screen = await loadDriveExample();
  runApp(
    MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: appTheme(),
      home: screen,
    ),
  );
}
