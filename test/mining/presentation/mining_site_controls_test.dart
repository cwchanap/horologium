import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:horologium/mining/mining_content.dart';
import 'package:horologium/mining/mining_state.dart';
import 'package:horologium/mining/presentation/mining_site_controls.dart';
import 'package:horologium/mining/site_deck_view.dart';

final _start = DateTime.utc(2026, 8, 26, 12);
final _content = MiningContentRegistry.stellarMining();

MiningSave _stateWith({int? cash, Map<MiningSiteId, SiteProgress>? sites}) {
  final initial = MiningSave.initial(nowUtc: _start);
  return initial.copyWith(
    cash: cash,
    sites: sites == null ? null : {...initial.sites, ...sites},
  );
}

SiteProgress _progress({MiningSiteStage stage = MiningSiteStage.prospect}) =>
    SiteProgress(
      stage: stage,
      commissioned: false,
      storedAmount: 0,
      rigPlacements: const [],
    );

SiteDeckView _deckView(MiningSave state) =>
    SiteDeckView.from(state: state, content: _content, isBusy: false);

/// Pumps one [MiningSiteStepPill] bound to [card], the way the Site Deck row
/// and the site sheet each host a single pill that can be re-pointed at
/// another site.
Future<void> _pumpPill(
  WidgetTester tester, {
  required MiningSiteCardView card,
  required List<MiningSiteId> surveyed,
  required List<MiningSiteId> built,
}) {
  return tester.pumpWidget(
    MaterialApp(
      theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
      home: Center(
        child: MiningSiteStepPill(
          card: card,
          onSurvey: () => surveyed.add(card.id),
          onBuild: () => built.add(card.id),
        ),
      ),
    ),
  );
}

void main() {
  testWidgets(
    'a prospect replaced by another surveyed site accepts Build at once',
    (tester) async {
      final view = _deckView(
        _stateWith(
          cash: 1000,
          sites: {
            MiningSiteId.carbonRidge: _progress(),
            MiningSiteId.graniteCrater: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        ),
      );
      final surveyed = <MiningSiteId>[];
      final built = <MiningSiteId>[];
      await _pumpPill(
        tester,
        card: view.card(MiningSiteId.carbonRidge),
        surveyed: surveyed,
        built: built,
      );

      // A different site takes over the same pill: the prospect-to-surveyed
      // transition belongs to no site here, so no guard may arm.
      await _pumpPill(
        tester,
        card: view.card(MiningSiteId.graniteCrater),
        surveyed: surveyed,
        built: built,
      );
      await tester.tap(find.byKey(const Key('site-card-graniteCrater-build')));
      await tester.pump();

      expect(built, <MiningSiteId>[MiningSiteId.graniteCrater]);
    },
  );

  testWidgets(
    'surveying one site then switching to another surveyed site accepts '
    'Build at once',
    (tester) async {
      final prospectView = _deckView(
        _stateWith(
          cash: 1000,
          sites: {
            MiningSiteId.carbonRidge: _progress(),
            MiningSiteId.graniteCrater: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        ),
      );
      final surveyedView = _deckView(
        _stateWith(
          cash: 1000,
          sites: {
            MiningSiteId.carbonRidge: _progress(
              stage: MiningSiteStage.surveyed,
            ),
            MiningSiteId.graniteCrater: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        ),
      );
      final surveyed = <MiningSiteId>[];
      final built = <MiningSiteId>[];
      await _pumpPill(
        tester,
        card: prospectView.card(MiningSiteId.carbonRidge),
        surveyed: surveyed,
        built: built,
      );

      // The real flow surveys first: the tap records the callback, then the
      // explicit surveyed fixture is repumped because the harness records
      // callbacks without mutating the card.
      await tester.tap(find.byKey(const Key('site-card-carbonRidge-survey')));
      await tester.pump();
      expect(surveyed, <MiningSiteId>[MiningSiteId.carbonRidge]);

      await _pumpPill(
        tester,
        card: surveyedView.card(MiningSiteId.carbonRidge),
        surveyed: surveyed,
        built: built,
      );

      // The same-site survey-to-build swap arms the shipped guard, so the
      // immediate second tap is still swallowed.
      await tester.tap(find.byKey(const Key('site-card-carbonRidge-build')));
      await tester.pump();
      expect(built, isEmpty);

      // Switching pins clears the guard: another surveyed site's Build tap
      // lands inside the same window.
      await _pumpPill(
        tester,
        card: surveyedView.card(MiningSiteId.graniteCrater),
        surveyed: surveyed,
        built: built,
      );
      await tester.tap(find.byKey(const Key('site-card-graniteCrater-build')));
      await tester.pump();

      expect(built, <MiningSiteId>[MiningSiteId.graniteCrater]);
    },
  );

  testWidgets(
    'the same-site survey-to-build swap still swallows the double tap',
    (tester) async {
      final prospectView = _deckView(
        _stateWith(
          cash: 1000,
          sites: {
            MiningSiteId.carbonRidge: _progress(),
            MiningSiteId.graniteCrater: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        ),
      );
      final surveyedView = _deckView(
        _stateWith(
          cash: 1000,
          sites: {
            MiningSiteId.carbonRidge: _progress(
              stage: MiningSiteStage.surveyed,
            ),
            MiningSiteId.graniteCrater: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        ),
      );
      final surveyed = <MiningSiteId>[];
      final built = <MiningSiteId>[];
      await _pumpPill(
        tester,
        card: prospectView.card(MiningSiteId.carbonRidge),
        surveyed: surveyed,
        built: built,
      );
      await _pumpPill(
        tester,
        card: surveyedView.card(MiningSiteId.carbonRidge),
        surveyed: surveyed,
        built: built,
      );

      await tester.tap(find.byKey(const Key('site-card-carbonRidge-build')));
      await tester.pump();
      expect(built, isEmpty);

      await tester.pump(const Duration(milliseconds: 301));
      await tester.tap(find.byKey(const Key('site-card-carbonRidge-build')));
      await tester.pump();
      expect(built, <MiningSiteId>[MiningSiteId.carbonRidge]);
    },
  );

  testWidgets(
    'the survey guard survives the step row reflowing between Row and Column',
    (tester) async {
      final prospectView = _deckView(
        _stateWith(
          cash: 1000,
          sites: {
            MiningSiteId.carbonRidge: _progress(),
            MiningSiteId.graniteCrater: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        ),
      );
      final surveyedView = _deckView(
        _stateWith(
          cash: 1000,
          sites: {
            MiningSiteId.carbonRidge: _progress(
              stage: MiningSiteStage.surveyed,
            ),
            MiningSiteId.graniteCrater: _progress(
              stage: MiningSiteStage.surveyed,
            ),
          },
        ),
      );
      final prospectCard = prospectView.card(MiningSiteId.carbonRidge);
      final surveyedCard = surveyedView.card(MiningSiteId.carbonRidge);

      // Measure the widths the row reserves — yield chip + 5 + sale chip +
      // 5 + pill — so the test can pick a size where the prospect row fits on
      // one line and the wider surveyed row must stack.
      late double prospectNeed;
      late double surveyedNeed;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
          home: Builder(
            builder: (context) {
              double need(MiningSiteCardView card) =>
                  MiningSiteYieldChip.reservedWidth(context, card) +
                  MiningSiteSaleChip.reservedWidth(context, card) +
                  MiningSiteStepPill.reservedWidth(context, card) +
                  10;
              prospectNeed = need(prospectCard);
              surveyedNeed = need(surveyedCard);
              return const SizedBox();
            },
          ),
        ),
      );
      final rowWidth = (prospectNeed + surveyedNeed) / 2;
      expect(prospectNeed, lessThan(rowWidth));
      expect(surveyedNeed, greaterThan(rowWidth));

      final surveyed = <MiningSiteId>[];
      final built = <MiningSiteId>[];
      Widget stepRow(MiningSiteCardView card) => MaterialApp(
        theme: ThemeData(brightness: Brightness.dark, fontFamily: 'Orbitron'),
        home: Center(
          child: SizedBox(
            width: rowWidth,
            height: 200,
            child: MiningSiteStepRow(
              card: card,
              onSurvey: () => surveyed.add(card.id),
              onBuild: () => built.add(card.id),
            ),
          ),
        ),
      );

      await tester.pumpWidget(stepRow(prospectCard));
      expect(
        tester.widget(find.byKey(const Key('site-card-carbonRidge-step-row'))),
        isA<Row>(),
      );

      // The wider surveyed pill flips the row to its stacked Column. The pill
      // must keep its State — and the guard it arms — across the swap.
      await tester.pumpWidget(stepRow(surveyedCard));
      expect(
        tester.widget(find.byKey(const Key('site-card-carbonRidge-step-row'))),
        isA<Column>(),
      );

      await tester.tap(find.byKey(const Key('site-card-carbonRidge-build')));
      await tester.pump();
      expect(built, isEmpty);

      await tester.pump(const Duration(milliseconds: 301));
      await tester.tap(find.byKey(const Key('site-card-carbonRidge-build')));
      await tester.pump();
      expect(built, <MiningSiteId>[MiningSiteId.carbonRidge]);
    },
  );
}
