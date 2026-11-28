import 'package:flutter_test/flutter_test.dart';
import 'package:imagia_mobile/api/projects_api.dart';

void main() {
  test('empty / partial project settings fall back to new-project defaults', () {
    ProjectDetail parse(Object? settings) => ProjectDetail.fromJson({
          'id': 'p', 'name': 'x', 'tileUrls': '[]', 'settings': settings,
        });
    expect(parse('{}').settings, isNull);
    final live = parse('{"mosaicMode":"portrait","density":120,"maxTileUses":1}').settings!;
    expect(live.mosaicMode, 'portrait');
    expect(live.density, 120);
    expect(live.tileRecolor, 1);
  });
}
