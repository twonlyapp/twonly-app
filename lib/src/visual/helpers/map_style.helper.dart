import 'package:material_ui/material_ui.dart';

String mapStyleForBrightness(Brightness brightness) =>
    brightness == Brightness.dark
    ? 'https://tiles.openfreemap.org/styles/fiord'
    : 'https://tiles.openfreemap.org/styles/positron';
