import 'package:flutter/rendering.dart' show RenderIgnorePointer;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

/// Asserts that no mounted [Scrollable] has its internal [RenderIgnorePointer]
/// stranded at `ignoring == true` once scrolling has settled — directly catching
/// the "can scroll home list, can't tap any conversation" deadlock class.
void expectNoStrandedScrollIgnorePointer(WidgetTester tester, String context) {
  for (final element in find.byType(Scrollable).evaluate()) {
    final state = (element as StatefulElement).state as ScrollableState;
    if (state.position.isScrollingNotifier.value) continue;
    void visit(Element child) {
      final ro = child.renderObject;
      if (ro is RenderIgnorePointer && child.widget is IgnorePointer) {
        expect(
          ro.ignoring,
          isFalse,
          reason: 'Stranded RenderIgnorePointer(ignoring=true) in $context',
        );
        return;
      }
      if (child.widget is Viewport) return;
      child.visitChildren(visit);
    }

    element.visitChildren(visit);
  }
}
