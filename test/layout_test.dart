import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:ps4_drop/main.dart' as app;

void main() {
  testWidgets('responsive transfer controls', (t) async {
    t.view.devicePixelRatio = 1;
    for (final w in [320, 390, 660, 980]) {
      t.view.physicalSize = Size(w.toDouble(), 810);
      app.main();
      await t.pumpAndSettle();
      expect(find.text('Connect'), findsOneWidget);
      expect(find.text('Find PS4'), findsOneWidget);
      expect(t.takeException(), isNull);
    }
  });
}
