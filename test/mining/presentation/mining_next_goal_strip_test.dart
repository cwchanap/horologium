import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/next_goal_view.dart';
import 'package:horologium/mining/presentation/mining_next_goal_strip.dart';
import 'package:horologium/mining/world_map_layout.dart';

import '../../support/test_fonts.dart';

const _commissionGoal = MiningNextGoalView(
  kind: MiningGoalKind.commissionSite,
  title: 'Reach the Landing Basin Motherlode',
  detail: 'Exhaust 2 more pockets: deploy a rig on an unexhausted pocket.',
  target: MiningGoalTarget.mineSite(MiningSiteId.landingBasin),
  cash: 100,
);

const _unlockGoal = MiningNextGoalView(
  kind: MiningGoalKind.surveySite,
  title: 'Survey Carbon Ridge',
  detail: 'Survey it next.',
  target: MiningGoalTarget.siteStep(MiningSiteId.carbonRidge),
  cash: 100,
  cashCost: 250,
);

Future<void> _pumpStrip(
  WidgetTester tester,
  MiningNextGoalView goal, {
  ValueChanged<MiningGoalTarget>? onSelected,
  MiningNextGoalStripLayout layout = MiningNextGoalStripLayout.standard,
  double width = 332,
  double? height,
  double textScale = 1,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
      home: MediaQuery(
        data: MediaQueryData(textScaler: TextScaler.linear(textScale)),
        child: Scaffold(
          body: Center(
            child: SizedBox(
              width: width,
              height: height,
              child: MiningNextGoalStrip(
                goal: goal,
                layout: layout,
                onSelected: onSelected ?? (_) {},
              ),
            ),
          ),
        ),
      ),
    ),
  );
}

void main() {
  // Real Orbitron metrics: the test font's square glyphs understate line
  // height and overstate width, hiding both overflow and truncation. The
  // loader serves byte-identical production fonts on Chrome too.
  setUpAll(loadProductionTestFonts);
  tearDownAll(restoreProductionFontsInWebTests);

  testWidgets('renders the label, title, and detail', (tester) async {
    await _pumpStrip(tester, _commissionGoal);

    expect(find.textContaining('NEXT GOAL'), findsOneWidget);
    expect(
      find.textContaining('Reach the Landing Basin Motherlode'),
      findsOneWidget,
    );
    expect(
      find.text(
        'Exhaust 2 more pockets: deploy a rig on an unexhausted pocket.',
      ),
      findsOneWidget,
    );
    expect(find.byKey(const Key('next-goal-cash')), findsNothing);
    expect(find.byKey(const Key('next-goal-progress-track')), findsNothing);
  });

  testWidgets('cash-gated goal shows its cash label and progress fill', (
    tester,
  ) async {
    await _pumpStrip(tester, _unlockGoal);

    expect(find.text('100 / 250'), findsOneWidget);
    final track = tester.getRect(
      find.byKey(const Key('next-goal-progress-track')),
    );
    final fill = tester.getRect(
      find.descendant(
        of: find.byKey(const Key('next-goal-progress-fill')),
        matching: find.byType(ColoredBox),
      ),
    );
    expect(fill.left, track.left);
    expect(fill.width, closeTo(track.width * 0.4, 0.01));
    expect(track.height, 3);
  });

  testWidgets('navigable goal is a semantic button that reports its target', (
    tester,
  ) async {
    final selected = <MiningGoalTarget>[];
    await _pumpStrip(tester, _commissionGoal, onSelected: selected.add);
    final semantics = tester.ensureSemantics();

    expect(find.byKey(const Key('next-goal-chevron')), findsOneWidget);
    final node = tester
        .getSemantics(find.byType(MiningNextGoalStrip))
        .getSemanticsData();
    expect(
      node.label,
      'Next goal: Reach the Landing Basin Motherlode. '
      'Exhaust 2 more pockets: deploy a rig on an unexhausted pocket.',
    );
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(find.byType(MiningNextGoalStrip));
    await tester.pump();
    expect(selected, [
      const MiningGoalTarget.mineSite(MiningSiteId.landingBasin),
    ]);

    tester.semantics.performAction(
      find.semantics.byLabel(_commissionGoal.semanticsLabel),
      SemanticsAction.tap,
    );
    expect(selected, hasLength(2));
    expect(tester.getSize(find.byType(MiningNextGoalStrip)).height, 76);
    semantics.dispose();
  });

  testWidgets('a site-step goal reports its site target', (tester) async {
    final selected = <MiningGoalTarget>[];
    await _pumpStrip(tester, _unlockGoal, onSelected: selected.add);
    final semantics = tester.ensureSemantics();

    expect(find.byKey(const Key('next-goal-chevron')), findsOneWidget);
    final node = tester
        .getSemantics(find.byType(MiningNextGoalStrip))
        .getSemanticsData();
    expect(
      node.label,
      'Next goal: Survey Carbon Ridge. Survey it next. '
      '100 of 250 cash.',
    );
    expect(node.flagsCollection.isButton, isTrue);
    expect(node.hasAction(SemanticsAction.tap), isTrue);

    await tester.tap(find.byType(MiningNextGoalStrip));
    await tester.pump();
    expect(selected, [
      const MiningGoalTarget.siteStep(MiningSiteId.carbonRidge),
    ]);
    semantics.dispose();
  });

  testWidgets('compact variant is a 48 px summary', (tester) async {
    await _pumpStrip(
      tester,
      _unlockGoal,
      layout: MiningNextGoalStripLayout.compact,
      width: 760,
    );

    expect(tester.getSize(find.byType(MiningNextGoalStrip)).height, 48);
    expect(find.textContaining('Survey it next.'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a narrow compact row reserves its reward suffix', (
    tester,
  ) async {
    const goal = MiningNextGoalView(
      kind: MiningGoalKind.commissionSite,
      title: 'Reach the Osmium Caldera Motherlode',
      detail: 'Recall a rig and deploy it on the Motherlode.',
      target: MiningGoalTarget.mineSite(MiningSiteId.osmiumCaldera),
      cash: 0,
      rewardCash: 90_000_000,
    );
    await _pumpStrip(
      tester,
      goal,
      layout: MiningNextGoalStripLayout.compact,
      width: 350,
      textScale: 1.3,
    );

    final reward = find.byKey(const Key('next-goal-reward'));
    expect(reward, findsOneWidget);
    expect(tester.widget<Text>(reward).data, '+90.00M');
    expect(
      tester.renderObject<RenderParagraph>(reward).didExceedMaxLines,
      isFalse,
      reason: 'the reserved reward must never be ellipsized',
    );
    expect(
      tester.getRect(reward).right,
      lessThanOrEqualTo(tester.getRect(find.byType(MiningNextGoalStrip)).right),
    );
    // The title yields first: the suffix paints at its natural height, so
    // only the shared column scale (none here) can shrink it — never a
    // row-level scale-down.
    expect(
      tester.getRect(reward).height,
      closeTo(tester.renderObject<RenderParagraph>(reward).size.height, 0.5),
      reason: 'the reward keeps natural size beside the ellipsized title',
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('compact suffixes allocate continuously, never cliff', (
    tester,
  ) async {
    const goal = MiningNextGoalView(
      kind: MiningGoalKind.commissionSite,
      title: 'Reach the Osmium Caldera Motherlode',
      detail: 'Recall a rig and deploy it on the Motherlode.',
      target: MiningGoalTarget.mineSite(MiningSiteId.osmiumCaldera),
      cash: 1_250_000,
      cashCost: 2_500_000,
      rewardCash: 90_000_000,
    );
    // The binary row switch used to flip regimes between 312 and 313:
    // painted suffix height jumped ~7.7 -> ~19.5 in a single dp. One
    // continuous allocation must keep every adjacent width smooth, with
    // the title ellipsizing into whatever the suffixes leave.
    var previous = -1.0;
    for (var w = 306.0; w <= 318.0; w += 1) {
      final reason = 'w=$w';
      await _pumpStrip(
        tester,
        goal,
        layout: MiningNextGoalStripLayout.compact,
        width: w,
        textScale: 1.3,
      );

      expect(tester.takeException(), isNull, reason: reason);
      final stripRect = tester.getRect(find.byType(MiningNextGoalStrip));
      final titleRect = tester.getRect(
        find.textContaining(goal.title, findRichText: true),
      );
      expect(
        titleRect.right,
        lessThanOrEqualTo(stripRect.right),
        reason: 'the title never overflows: $reason',
      );
      final painted = tester
          .getRect(find.byKey(const Key('next-goal-reward')))
          .height;
      if (previous >= 0) {
        expect(
          painted / previous,
          inInclusiveRange(0.75, 1.3),
          reason:
              'suffix scale must not cliff between ${w - 1} and $w: '
              '$previous -> $painted',
        );
      }
      previous = painted;
    }
    // Past the allocation knee the suffixes reach their natural size.
    await _pumpStrip(
      tester,
      goal,
      layout: MiningNextGoalStripLayout.compact,
      width: 350,
      textScale: 1.3,
    );
    final plateau = tester
        .getRect(find.byKey(const Key('next-goal-reward')))
        .height;
    expect(
      plateau / previous,
      inInclusiveRange(0.95, 1.05),
      reason: 'wide widths paint the suffix at natural size',
    );
  });

  testWidgets('extreme compact suffixes scale without flex overflow', (
    tester,
  ) async {
    const goal = MiningNextGoalView(
      kind: MiningGoalKind.commissionSite,
      title: 'Reach the Titanium Highlands Motherlode',
      detail: 'Recall a rig from another site and deploy it on the Motherlode.',
      target: MiningGoalTarget.mineSite(MiningSiteId.titaniumHighlands),
      cash: 12_000_000,
      cashCost: 30_000_000,
      rewardCash: 90_000_000,
    );
    await _pumpStrip(
      tester,
      goal,
      layout: MiningNextGoalStripLayout.compact,
      width: 220,
      textScale: 1.3,
    );

    // At 220dp the measured suffixes plus the title floor allocate
    // ~46% scale — larger than the ~23% the old uniform-scaled row
    // painted here — and presence and bounds remain the contract.
    expect(tester.takeException(), isNull);
    final stripRect = tester.getRect(find.byType(MiningNextGoalStrip));
    for (final key in [
      const Key('next-goal-reward'),
      const Key('next-goal-cash'),
    ]) {
      final suffix = find.byKey(key);
      expect(suffix, findsOneWidget);
      expect(
        tester.renderObject<RenderParagraph>(suffix).didExceedMaxLines,
        isFalse,
        reason: '$key must never ellipsize',
      );
      final suffixRect = tester.getRect(suffix);
      expect(suffixRect.width, greaterThan(0), reason: '$key must paint');
      expect(
        suffixRect.height,
        greaterThan(7),
        reason:
            '$key keeps far more than the old uniform-scaled ~4.5dp: '
            '${suffixRect.height}',
      );
      expect(
        suffixRect.right,
        lessThanOrEqualTo(stripRect.right),
        reason: '$key must paint inside the strip',
      );
    }
    // The guidance keeps its own line under the title row.
    final detailRect = tester.getRect(find.text(goal.detail));
    final titleRect = tester.getRect(
      find.textContaining(goal.title, findRichText: true),
    );
    expect(
      detailRect.top,
      greaterThan(titleRect.bottom - 1),
      reason: 'the detail stays on its own line',
    );
  });

  testWidgets('a navigable goal without a handler is informational', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: MiningNextGoalStrip(goal: _commissionGoal, onSelected: null),
        ),
      ),
    );
    final semantics = tester.ensureSemantics();

    expect(find.byKey(const Key('next-goal-chevron')), findsNothing);
    final node = tester
        .getSemantics(find.byType(MiningNextGoalStrip))
        .getSemanticsData();
    expect(node.flagsCollection.isButton, isFalse);
    expect(node.hasAction(SemanticsAction.tap), isFalse);
    semantics.dispose();
  });

  testWidgets('large text keeps both lines visible at the 1.3 cap', (
    tester,
  ) async {
    for (final textScale in [1.5, 2.0, 3.0]) {
      for (final goal in [_commissionGoal, _unlockGoal]) {
        for (final layout in [
          MiningNextGoalStripLayout.standard,
          MiningNextGoalStripLayout.compact,
        ]) {
          final compact = layout == MiningNextGoalStripLayout.compact;
          final reason = '$textScale ${goal.title} layout=$layout';
          await _pumpStrip(
            tester,
            goal,
            layout: layout,
            width: compact ? 850 : 332,
            textScale: textScale,
          );

          expect(tester.takeException(), isNull, reason: reason);
          final strip = tester.getRect(find.byType(MiningNextGoalStrip));
          expect(strip.height, compact ? 48 : 76, reason: reason);
          expect(
            find.byKey(const Key('next-goal-cash')),
            goal.isCashGated ? findsOneWidget : findsNothing,
            reason: reason,
          );
          final title = find.textContaining(goal.title);
          expect(
            tester.renderObject<RenderParagraph>(title).textScaler.scale(10),
            closeTo(13, 0.001),
            reason: reason,
          );
          if (compact) continue;

          // Portrait keeps the detail on its own line inside the strip.
          final detail = find.text(goal.detail);
          expect(detail, findsOneWidget, reason: reason);
          final detailRect = tester.getRect(detail);
          expect(detailRect.top, greaterThan(tester.getRect(title).top));
          expect(detailRect.bottom, lessThanOrEqualTo(strip.bottom));
        }
      }
    }
  });

  testWidgets('portrait title keeps its own full line beside a large cost', (
    tester,
  ) async {
    const goal = MiningNextGoalView(
      kind: MiningGoalKind.surveySite,
      title: 'Survey Cobalt Chasm',
      detail: 'Survey it next.',
      target: MiningGoalTarget.siteStep(MiningSiteId.cobaltChasm),
      cash: 25_000,
      cashCost: 30_000,
    );
    // 332 and 374 are the strip widths on 360 and 402 px portrait decks.
    for (final (width, textScale) in [(332.0, 1.0), (374.0, 2.0)]) {
      final reason = '$width at $textScale';
      await _pumpStrip(tester, goal, width: width, textScale: textScale);

      expect(tester.takeException(), isNull, reason: reason);
      expect(
        tester
            .renderObject<RenderParagraph>(find.textContaining(goal.title))
            .didExceedMaxLines,
        isFalse,
        reason: reason,
      );
      expect(
        tester.getCenter(find.byKey(const Key('next-goal-cash'))).dy,
        closeTo(tester.getCenter(find.text(goal.detail)).dy, 2),
        reason: 'cash shares the detail line: $reason',
      );
    }
  }, skip: kIsWeb);

  testWidgets('long copy ellipsizes at 1.3 text scale without overflow', (
    tester,
  ) async {
    const longGoal = MiningNextGoalView(
      kind: MiningGoalKind.commissionSite,
      title: 'Reach the Titanium Highlands Motherlode',
      detail: 'Recall a rig from another site and deploy it on the Motherlode.',
      target: MiningGoalTarget.mineSite(MiningSiteId.titaniumHighlands),
      cash: 12_000,
      cashCost: 25_000,
      rewardCash: 90_000_000,
    );
    for (final layout in [
      MiningNextGoalStripLayout.standard,
      MiningNextGoalStripLayout.compact,
    ]) {
      await _pumpStrip(
        tester,
        longGoal,
        layout: layout,
        width: layout == MiningNextGoalStripLayout.compact ? 850 : 332,
        textScale: 1.3,
      );
      expect(tester.takeException(), isNull, reason: 'layout=$layout');
    }
  });

  testWidgets('portrait detail wraps to two Orbitron lines beside the cash', (
    tester,
  ) async {
    const goal = MiningNextGoalView(
      kind: MiningGoalKind.commissionSite,
      title: 'Reach the Titanium Highlands Motherlode',
      detail: 'Recall a rig from another site and deploy it on the Motherlode.',
      target: MiningGoalTarget.mineSite(MiningSiteId.titaniumHighlands),
      cash: 12_000,
      cashCost: 25_000,
      rewardCash: 90_000_000,
    );
    for (final (width, textScale, twoLines) in [
      (320.0, 1.3, 40.0),
      (332.0, 1.0, 32.0),
      (332.0, 1.3, 40.0),
      (374.0, 1.3, 40.0),
    ]) {
      final reason = '$width at $textScale';
      await _pumpStrip(tester, goal, width: width, textScale: textScale);

      expect(tester.takeException(), isNull, reason: reason);
      expect(
        tester.getSize(find.byType(MiningNextGoalStrip)).height,
        76,
        reason: reason,
      );
      final detail = tester.renderObject<RenderParagraph>(
        find.text(goal.detail),
      );
      expect(
        detail.size.height,
        closeTo(twoLines, 0.5),
        reason: 'detail must occupy two lines, not one: $reason',
      );
      final detailRect = tester.getRect(find.text(goal.detail));
      expect(
        detailRect.width,
        greaterThan(40),
        reason: 'detail keeps usable width beside both suffixes: $reason',
      );
      expect(
        detailRect.bottom,
        lessThanOrEqualTo(
          tester.getRect(find.byType(MiningNextGoalStrip)).bottom,
        ),
        reason: reason,
      );
    }

    await _pumpStrip(
      tester,
      goal,
      layout: MiningNextGoalStripLayout.compact,
      width: 850,
      textScale: 1.3,
    );
    expect(tester.takeException(), isNull);
    expect(tester.getSize(find.byType(MiningNextGoalStrip)).height, 48);
    expect(
      tester
          .renderObject<RenderParagraph>(
            find.byKey(const Key('next-goal-reward')),
          )
          .maxLines,
      1,
      reason: 'the compact landscape strip stays a single line',
    );
  }, skip: kIsWeb);

  group('slot layout', () {
    testWidgets('fills the slot with title and detail on own lines', (
      tester,
    ) async {
      await _pumpStrip(
        tester,
        _unlockGoal,
        layout: MiningNextGoalStripLayout.slot,
        width: 332,
        height: 104,
      );

      expect(tester.takeException(), isNull);
      expect(
        tester.getSize(find.byType(MiningNextGoalStrip)),
        const Size(332, 104),
      );
      final title = tester.getRect(find.textContaining('Survey Carbon Ridge'));
      final detail = tester.getRect(find.text('Survey it next.'));
      final strip = tester.getRect(find.byType(MiningNextGoalStrip));
      expect(detail.top, greaterThan(title.bottom - 1));
      expect(detail.bottom, lessThanOrEqualTo(strip.bottom));
      expect(
        tester.getCenter(find.byKey(const Key('next-goal-cash'))).dy,
        lessThan(detail.top),
        reason: 'the cash suffix rides the title row, not the detail line',
      );
    });

    testWidgets('scales down only when the copy cannot fit', (tester) async {
      const longGoal = MiningNextGoalView(
        kind: MiningGoalKind.commissionSite,
        title: 'Reach the Osmium Caldera Motherlode',
        detail:
            'Exhaust 2 more lodes: recall a rig and deploy it on an '
            'unexhausted lode.',
        target: MiningGoalTarget.mineSite(MiningSiteId.osmiumCaldera),
        cash: 12_000,
        cashCost: 25_000,
        rewardCash: 90_000_000,
      );
      for (final (width, textScale) in [(332.0, 1.0), (220.0, 1.3)]) {
        final reason = '$width at $textScale';
        await _pumpStrip(
          tester,
          longGoal,
          layout: MiningNextGoalStripLayout.slot,
          width: width,
          height: 104,
          textScale: textScale,
        );

        expect(tester.takeException(), isNull, reason: reason);
        final strip = tester.getRect(find.byType(MiningNextGoalStrip));
        expect(strip.size, Size(width, 104), reason: reason);
        expect(
          find.byKey(const Key('next-goal-reward')),
          findsOneWidget,
          reason: reason,
        );
        expect(
          find.byKey(const Key('next-goal-cash')),
          findsOneWidget,
          reason: reason,
        );
      }
    });

    testWidgets('a long commission detail wraps to two lines at painted '
        'scale', (tester) async {
      const goal = MiningNextGoalView(
        kind: MiningGoalKind.commissionSite,
        title: 'Reach the Landing Basin Motherlode',
        detail: 'Exhaust 2 more seams: deploy a rig on one.',
        target: MiningGoalTarget.mineSite(MiningSiteId.landingBasin),
        cash: 100,
      );
      // 220 and 332 are the slot widths on landscape and 360px portrait
      // maps; the detail must wrap inside them instead of shrinking.
      for (final (width, textScale, lines) in [
        (220.0, 1.0, 32.0),
        (332.0, 1.0, 32.0),
        (332.0, 1.3, 40.0),
      ]) {
        final reason = '$width at $textScale';
        await _pumpStrip(
          tester,
          goal,
          layout: MiningNextGoalStripLayout.slot,
          width: width,
          height: 104,
          textScale: textScale,
        );

        expect(tester.takeException(), isNull, reason: reason);
        final detail = tester.renderObject<RenderParagraph>(
          find.text(goal.detail),
        );
        expect(detail.didExceedMaxLines, isFalse, reason: reason);
        expect(
          detail.size.height,
          closeTo(lines, 0.5),
          reason: 'the detail must wrap to two lines, not scale away: $reason',
        );
        // The painted rect carries the FittedBox transform, so equality
        // with the natural height proves no scale-down happened.
        expect(
          tester.getRect(find.text(goal.detail)).height,
          closeTo(detail.size.height, 0.5),
          reason: 'the detail paints at ambient scale: $reason',
        );
      }

      // A slot too short for the wrapped copy still engages the
      // scale-down fallback rather than overflowing.
      await _pumpStrip(
        tester,
        goal,
        layout: MiningNextGoalStripLayout.slot,
        width: 220,
        height: 56,
      );
      expect(tester.takeException(), isNull);
      final detail = tester.renderObject<RenderParagraph>(
        find.text(goal.detail),
      );
      expect(
        tester.getRect(find.text(goal.detail)).height,
        lessThan(detail.size.height),
        reason: 'genuine vertical overflow still scales the copy down',
      );
    }, skip: kIsWeb);

    testWidgets('short copy keeps its full title beside the cash suffix', (
      tester,
    ) async {
      const goal = MiningNextGoalView(
        kind: MiningGoalKind.surveySite,
        title: 'Survey Carbon Ridge',
        detail: 'Survey it next.',
        target: MiningGoalTarget.siteStep(MiningSiteId.carbonRidge),
        cash: 412,
        cashCost: 40,
      );
      // 332 is the portrait slot width and 300 the landscape ceiling:
      // the authored title plus its '412 / 40' suffix must show in full —
      // the row scales down as one unit rather than ellipsizing the
      // title, and the suffix stays adjacent to it (a flex share would
      // leave a ~half-row gap). The painted gap is 6dp times the row's
      // scale-down factor, so it stays well under the natural 6dp.
      for (final width in [332.0, 300.0]) {
        final reason = '$width';
        await _pumpStrip(
          tester,
          goal,
          layout: MiningNextGoalStripLayout.slot,
          width: width,
          height: 104,
        );

        expect(tester.takeException(), isNull, reason: reason);
        final titleFinder = find.text(
          'NEXT GOAL  Survey Carbon Ridge',
          findRichText: true,
        );
        final title = tester.renderObject<RenderParagraph>(titleFinder);
        expect(title.didExceedMaxLines, isFalse, reason: reason);
        final titleRect = tester.getRect(titleFinder);
        expect(
          titleRect.width,
          greaterThan(150),
          reason: 'the title keeps a readable scale, not a sliver: $reason',
        );
        final cashRect = tester.getRect(
          find.byKey(const Key('next-goal-cash')),
        );
        final gap = cashRect.left - titleRect.right;
        expect(gap, greaterThan(0), reason: reason);
        expect(
          gap,
          lessThan(8),
          reason: 'the suffix stays adjacent to the title: $reason',
        );
      }
    }, skip: kIsWeb);

    testWidgets('real commission guidance paints complete in narrow '
        'landscape slots', (tester) async {
      // The authored Orbitron copy wraps to three lines in the 300dp
      // slot's text column and five in the 220dp one (20.0dp lines).
      // The slot must paint every glyph: the wide slot shows all lines
      // at ambient scale, and the narrowest fixed slot scales the
      // complete copy down instead of ellipsizing it.
      for (final (width, naturalHeight, expectScaled) in [
        (300.0, 60.0, false),
        (220.0, 100.0, true),
      ]) {
        final reason = '$width';
        await _pumpStrip(
          tester,
          _commissionGoal,
          layout: MiningNextGoalStripLayout.slot,
          width: width,
          height: 116,
          textScale: 1.3,
        );

        expect(tester.takeException(), isNull, reason: reason);
        final detailFinder = find.text(_commissionGoal.detail);
        final detail = tester.renderObject<RenderParagraph>(detailFinder);
        expect(detail.didExceedMaxLines, isFalse, reason: reason);
        expect(
          detail.size.height,
          closeTo(naturalHeight, 0.5),
          reason: 'natural wrapped height: $reason',
        );
        final detailRect = tester.getRect(detailFinder);
        final stripRect = tester.getRect(find.byType(MiningNextGoalStrip));
        expect(
          detailRect.left,
          greaterThanOrEqualTo(stripRect.left),
          reason: reason,
        );
        expect(
          detailRect.right,
          lessThanOrEqualTo(stripRect.right),
          reason: reason,
        );
        expect(
          detailRect.top,
          greaterThanOrEqualTo(stripRect.top),
          reason: reason,
        );
        expect(
          detailRect.bottom,
          lessThanOrEqualTo(stripRect.bottom),
          reason: reason,
        );
        if (expectScaled) {
          expect(
            detailRect.height,
            lessThan(detail.size.height),
            reason: 'the narrowest slot engages scale-down: $reason',
          );
        } else {
          expect(
            detailRect.height,
            closeTo(detail.size.height, 0.5),
            reason: 'the wide slot paints at ambient scale: $reason',
          );
        }
        // Probe the tail, not the first glyph: an end-ellipsis drops the
        // overflowed glyphs from layout, so they have no selection boxes.
        final text = _commissionGoal.detail;
        for (var i = text.length - 20; i < text.length; i++) {
          expect(
            detail
                .getBoxesForSelection(
                  TextSelection(baseOffset: i, extentOffset: i + 1),
                )
                .isNotEmpty,
            isTrue,
            reason: 'trailing glyph $i must paint: $reason',
          );
        }
      }
    });

    testWidgets('extreme recall guidance ellipsizes at the legibility '
        'floor', (tester) async {
      // The longest authored copy — the storage-full recall sequence —
      // needs more than six wrapped lines at the 220dp slot at both text
      // scales, so the cap engages. Ellipsizing is the designed failure
      // mode here; the painted scale must stay at the legibility floor
      // rather than the ~41% the uncapped column produced.
      const goal = MiningNextGoalView(
        kind: MiningGoalKind.commissionSite,
        title: 'Reach the Landing Basin Motherlode',
        detail:
            'Sell cargo first, keep storage below full until its mine is '
            'dry, then sell again and recall a rig from another site to '
            'the Motherlode before refill.',
        target: MiningGoalTarget.mineSite(MiningSiteId.landingBasin),
        cash: 100,
      );
      // Six wrapped lines at the ambient line height: 20dp at 1.3 scale,
      // 16dp at 1.0. A five-line cap would measure four lines short. The
      // slot heights are the production ones — 116 at 1.3, 104 at 1.0.
      for (final (textScale, sixLines) in [(1.3, 120.0), (1.0, 96.0)]) {
        final reason = 'scale=$textScale';
        await _pumpStrip(
          tester,
          goal,
          layout: MiningNextGoalStripLayout.slot,
          width: 220,
          height: worldMapSlotHeight(TextScaler.linear(textScale)),
          textScale: textScale,
        );

        expect(tester.takeException(), isNull, reason: reason);
        final detailFinder = find.text(goal.detail);
        final detail = tester.renderObject<RenderParagraph>(detailFinder);
        expect(
          detail.didExceedMaxLines,
          isTrue,
          reason: 'the six-line cap must engage on the extreme copy',
        );
        expect(
          detail.size.height,
          closeTo(sixLines, 0.5),
          reason: 'exactly six wrapped lines paint: $reason',
        );
        final detailRect = tester.getRect(detailFinder);
        final stripRect = tester.getRect(find.byType(MiningNextGoalStrip));
        expect(
          detailRect.height,
          greaterThanOrEqualTo(detail.size.height * 0.7),
          reason:
              'the cap keeps the detail at the legibility floor: '
              'painted ${detailRect.height} vs natural ${detail.size.height}',
        );
        expect(detailRect.left, greaterThanOrEqualTo(stripRect.left));
        expect(detailRect.right, lessThanOrEqualTo(stripRect.right));
        expect(detailRect.top, greaterThanOrEqualTo(stripRect.top));
        expect(detailRect.bottom, lessThanOrEqualTo(stripRect.bottom));
        // Every painted glyph — hence every painted line — stays inside
        // the strip; glyphs the ellipsis dropped have no selection boxes.
        // The boxes are in the paragraph's local space, so map them
        // through its FittedBox transform before comparing.
        for (var i = 0; i < goal.detail.length; i++) {
          for (final box in detail.getBoxesForSelection(
            TextSelection(baseOffset: i, extentOffset: i + 1),
          )) {
            final topLeft = detail.localToGlobal(Offset(box.left, box.top));
            final bottomRight = detail.localToGlobal(
              Offset(box.right, box.bottom),
            );
            expect(
              topLeft.dx,
              greaterThanOrEqualTo(stripRect.left - 0.5),
              reason: 'glyph $i paints left of the strip',
            );
            expect(
              bottomRight.dx,
              lessThanOrEqualTo(stripRect.right + 0.5),
              reason: 'glyph $i paints right of the strip',
            );
            expect(
              topLeft.dy,
              greaterThanOrEqualTo(stripRect.top - 0.5),
              reason: 'glyph $i paints above the strip',
            );
            expect(
              bottomRight.dy,
              lessThanOrEqualTo(stripRect.bottom + 0.5),
              reason: 'glyph $i paints below the strip',
            );
          }
        }
      }
    });
  });
}
