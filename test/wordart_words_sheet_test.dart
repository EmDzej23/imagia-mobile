import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/screens/create/wordart_words_sheet.dart';

void main() {
  Future<String?> run(
    WidgetTester t,
    String value,
    Future<void> Function() act,
  ) async {
    String? applied;
    await t.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (ctx) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => showWordArtWordsSheet(
                  ctx,
                  value: value,
                  onApply: (v) => applied = v,
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('open'));
    await t.pumpAndSettle();
    await act();
    return applied;
  }

  testWidgets('add, paste list, too long, close applies incl. draft', (
    t,
  ) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    final applied = await run(t, 'mom\ndad', () async {
      expect(
        find.text('2 of 8 words — add 6 more for the best look'),
        findsOneWidget,
      );
      await t.enterText(find.byType(TextField).first, 'home • sea • Mom');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(find.text('sea'), findsOneWidget);
      await t.enterText(
        find.byType(TextField).first,
        'one two three four five six',
      );
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      expect(find.textContaining('at most 5 words'), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'Ana');
      await t.pump();
      expect(find.text('✨ Show in picture'), findsOneWidget);
      // Close by tapping above the sheet — the half-typed word still lands.
      await t.tapAt(const Offset(10, 10));
      await t.pumpAndSettle();
    });
    expect(applied, 'mom\ndad\nhome\nsea\nAna');
  });

  testWidgets('theme, edit row, remove, clear + undo, unchanged = no apply', (
    t,
  ) async {
    t.view.physicalSize = const Size(390 * 3, 844 * 3);
    t.view.devicePixelRatio = 3;
    var applied = await run(t, '', () async {
      await t.tap(find.text('🐾 Pet'));
      await t.pump();
      expect(find.text('✓ 8 words — looking rich'), findsOneWidget);
      await t.tap(find.text('buddy'));
      await t.pump();
      await t.enterText(find.byType(TextField).last, 'Rex');
      await t.testTextInput.receiveAction(TextInputAction.done);
      await t.pump();
      await t.tap(find.byTooltip('Remove "loyal"'));
      await t.pump();
      await t.tap(find.text('Clear all'));
      await t.pump();
      await t.tap(find.text('Undo clear'));
      await t.pump();
      await t.tap(find.text('✨ Show in picture'));
      await t.pumpAndSettle();
    });
    expect(applied, 'best friend\nRex\ncuddles\nplaytime\nlove\nhome\nforever');
    applied = await run(t, 'a\nb', () async {
      await t.tap(find.text('Done'));
      await t.pumpAndSettle();
    });
    expect(applied, isNull);
  });
}
