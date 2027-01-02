import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:broken_iptv/presentation/common/tv_focusable.dart';

void main() {
  testWidgets('un pulsante con la sola icona risponde anche sul bordo', (t) async {
    var taps = 0;
    await t.pumpWidget(MaterialApp(
      home: Center(
        child: TvIconButton(icon: const Icon(Icons.search), onPressed: () => taps++),
      ),
    ));
    final box = t.getRect(find.byType(TvFocusable));
    expect(box.width, greaterThan(40));
    await t.tapAt(box.center);
    expect(taps, 1);
    // Il dito che cade fra il disegno e il bordo del pulsante.
    for (final corner in [box.topLeft, box.topRight, box.bottomLeft, box.bottomRight]) {
      await t.tapAt(Offset.lerp(corner, box.center, 0.2)!);
    }
    expect(taps, 5);
  });
}
