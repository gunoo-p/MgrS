import 'package:flutter_test/flutter_test.dart';
import 'package:skill_gui/features/ranking/models/ranking_models.dart';

import 'hub_fakes.dart';

void main() {
  test('RankingView apiValue', () {
    expect(RankingView.stars.apiValue, 'stars');
    expect(RankingView.newest.apiValue, 'newest');
    expect(RankingView.values, hasLength(2));
  });

  test('형식이 틀린 항목은 FormatException', () {
    expect(() => SkillRankItem.fromJson('문자열'), throwsFormatException);
    expect(
      () => SkillRankItem.fromJson({...hubItem('a'), 'stars': '많음'}),
      throwsFormatException,
    );
    expect(
      () => SkillRankItem.fromJson({...hubItem('a'), 'source': null}),
      throwsFormatException,
    );
  });

  test('응답 전체 형식이 틀리면 FormatException', () {
    expect(() => RankingPage.fromJson('문자열', 0), throwsFormatException);
    expect(
      () => RankingPage.fromJson({'total': 1, 'results': 1}, 0),
      throwsFormatException,
    );
  });
}
