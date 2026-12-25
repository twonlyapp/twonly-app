import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lottie/lottie.dart';
import 'package:material_ui/material_ui.dart';

/// Paints its child normally but reports a NaN transform to descendants that
/// ask for their global position, as a degenerate ancestor transform can.
class _NanTransform extends SingleChildRenderObjectWidget {
  const _NanTransform({required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) => _RenderNan();
}

class _RenderNan extends RenderProxyBox {
  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    transform.scaleByDouble(double.nan, double.nan, 1, 1);
  }
}

// One solid square, so the composition has something to draw.
final _composition = Uint8List.fromList(
  utf8.encode(
    jsonEncode({
      'v': '5.7.4',
      'fr': 30,
      'ip': 0,
      'op': 30,
      'w': 100,
      'h': 100,
      'layers': [
        {
          'ty': 1,
          'ind': 1,
          'ip': 0,
          'op': 30,
          'st': 0,
          'sw': 100,
          'sh': 100,
          'sc': '#ff0000',
          'ks': <String, Object>{},
        },
      ],
    }),
  ),
);

void main() {
  testWidgets('raster cache falls back to drawing for non-finite bounds', (
    tester,
  ) async {
    var loaded = false;
    await tester.pumpWidget(
      Center(
        child: SizedBox(
          width: 18,
          height: 18,
          child: _NanTransform(
            child: Lottie.memory(
              _composition,
              renderCache: RenderCache.raster,
              onLoaded: (_) => loaded = true,
            ),
          ),
        ),
      ),
    );
    for (var i = 0; i < 10 && !loaded; i++) {
      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pump();
    }
    expect(loaded, isTrue);
    await tester.pump(const Duration(milliseconds: 16));
    expect(tester.takeException(), isNull);
  });
}
