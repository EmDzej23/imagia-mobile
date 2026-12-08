import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/theme/app_colors.dart';
import 'package:imagia_mobile/theme/theme_mode.dart';

/// A const widget deep in the tree, with state, reading [AppColors] at build time.
class _Swatch extends StatefulWidget {
  const _Swatch();
  @override
  State<_Swatch> createState() => _SwatchState();
}

class _SwatchState extends State<_Swatch> {
  int counter = 7; // must survive the switch
  @override
  Widget build(BuildContext context) =>
      ColoredBox(key: const Key('box'), color: AppColors.surface, child: Text('$counter'));
}

void main() {
  tearDown(() => AppColors.use(AppPalette.dark));

  test('paletteFor: system follows the phone, explicit choices win', () {
    expect(paletteFor(AppThemeChoice.system, Brightness.light), AppPalette.light);
    expect(paletteFor(AppThemeChoice.system, Brightness.dark), AppPalette.dark);
    expect(paletteFor(AppThemeChoice.light, Brightness.dark), AppPalette.light);
    expect(paletteFor(AppThemeChoice.dark, Brightness.light), AppPalette.dark);
  });

  testWidgets('switching palettes repaints const widgets and keeps their state', (t) async {
    AppColors.use(AppPalette.dark);
    await t.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: Padding(padding: EdgeInsets.all(4), child: _Swatch())),
      ),
    );
    ColoredBox box() => t.widget<ColoredBox>(find.byKey(const Key('box')));
    expect(box().color, AppPalette.dark.surface);
    t.state<_SwatchState>(find.byType(_Swatch)).counter = 42;

    AppColors.use(AppPalette.light);
    rebuildAllWidgets(t.element(find.byType(Directionality)));
    await t.pump();
    expect(box().color, AppPalette.light.surface);
    expect(find.text('42'), findsOneWidget);
  });
}
