import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/presentation/mining_action_pill.dart';

void main() {
  testWidgets('a disabled action pill ignores a non-null tap callback', (
    tester,
  ) async {
    var taps = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: MiningActionPill(
            buttonKey: const Key('test-action-pill'),
            icons: const [Icon(Icons.add_rounded)],
            text: '1.5x',
            semanticLabel: 'Test action',
            enabled: false,
            onTap: () => taps++,
          ),
        ),
      ),
    );

    final semantics = tester.ensureSemantics();
    expect(
      tester
          .getSemantics(find.bySemanticsLabel('Test action'))
          .getSemanticsData()
          .hasAction(SemanticsAction.tap),
      isFalse,
    );

    await tester.tap(find.byKey(const Key('test-action-pill')));
    await tester.pump();

    expect(taps, 0);
    semantics.dispose();
  });
}
