import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skill_gui/features/ranking/widgets/ranking_list_tile.dart';
import 'package:skill_gui/features/ranking/widgets/ranking_state_view.dart';

// 테스트용 가짜 데이터: 아래 이름·수치는 모두 동작 확인용 임의 값이다.
Widget _wrap(Widget child) => MaterialApp(home: Scaffold(body: child));

void main() {
  group('RankingListTile', () {
    testWidgets('순위·이름·한 줄 설명을 보여 주고 source와 설치 수는 없다', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const RankingListTile(
            rank: 3,
            name: 'fake-skill',
            source: 'fake/source',
            summary: '가짜 짧은 설명',
          ),
        ),
      );
      expect(find.text('3'), findsOneWidget);
      expect(find.text('fake-skill'), findsOneWidget);
      expect(find.text('가짜 짧은 설명'), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('ranking-tile-summary')))
            .maxLines,
        1,
      );
      expect(find.text('fake/source'), findsNothing);
      expect(find.byKey(const Key('ranking-tile-installs')), findsNothing);
      expect(find.byKey(const Key('ranking-tile-installed')), findsNothing);
    });

    testWidgets('stars 가 있으면 ★ 스타 수를, 없으면 아무것도 보이지 않습니다', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const RankingListTile(rank: 1, name: 'a', source: 's', stars: 318029),
        ),
      );
      expect(find.text('★ 318,029'), findsOneWidget);

      await tester.pumpWidget(
        _wrap(const RankingListTile(rank: 1, name: 'a', source: 's')),
      );
      expect(find.byKey(const Key('ranking-tile-stars')), findsNothing);
    });

    testWidgets('카테고리 배지는 이름 바로 옆 같은 줄, 스타는 오른쪽', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const RankingListTile(
            rank: 1,
            name: 'fake-skill',
            source: 's',
            stars: 12,
            category: '백엔드',
          ),
        ),
      );
      final name = tester.getRect(find.byKey(const Key('ranking-tile-name')));
      final badge = tester.getRect(
        find.byKey(const Key('ranking-tile-category')),
      );
      final stars = tester.getRect(find.byKey(const Key('ranking-tile-stars')));
      expect(badge.left - name.right, lessThan(16));
      expect(badge.center.dy, closeTo(name.center.dy, 4));
      expect(stars.left, greaterThan(badge.right));
    });

    testWidgets('installed 면 맨 오른쪽에 설치됨 체크를 붙입니다', (tester) async {
      await tester.pumpWidget(
        _wrap(
          const RankingListTile(
            rank: 1,
            name: 'fake-skill',
            source: 'fake/source',
            stars: 1,
            installed: true,
          ),
        ),
      );
      expect(find.byTooltip('설치됨'), findsOneWidget);
      final check = tester.getCenter(
        find.byKey(const Key('ranking-tile-installed')),
      );
      final stars = tester.getCenter(
        find.byKey(const Key('ranking-tile-stars')),
      );
      expect(check.dx, greaterThan(stars.dx));
    });

    test('formatCount 는 천 단위 쉼표를 넣는다', () {
      expect(RankingListTile.formatCount(0), '0');
      expect(RankingListTile.formatCount(999), '999');
      expect(RankingListTile.formatCount(1000), '1,000');
      expect(RankingListTile.formatCount(1234567), '1,234,567');
    });
  });

  group('RankingStateView', () {
    testWidgets('로딩 상태', (tester) async {
      await tester.pumpWidget(_wrap(const RankingStateView.loading()));
      expect(find.byKey(const Key('ranking-state-loading')), findsOneWidget);
      expect(find.byKey(const Key('ranking-state-error')), findsNothing);
      expect(find.byKey(const Key('ranking-state-empty')), findsNothing);
    });

    testWidgets('오류 상태는 메시지를 숨기지 않고 보여 준다', (tester) async {
      var retried = 0;
      await tester.pumpWidget(
        _wrap(
          RankingStateView.error(
            message: '테스트용 오류 메시지',
            onRetry: () => retried++,
          ),
        ),
      );
      expect(find.byKey(const Key('ranking-state-error')), findsOneWidget);
      expect(find.text('테스트용 오류 메시지'), findsOneWidget);

      await tester.tap(find.byKey(const Key('ranking-state-retry')));
      expect(retried, 1);
    });

    testWidgets('onRetry 가 없으면 다시 시도 버튼이 없습니다', (tester) async {
      await tester.pumpWidget(
        _wrap(const RankingStateView.error(message: '오류')),
      );
      expect(find.byKey(const Key('ranking-state-retry')), findsNothing);
    });

    testWidgets('빈 상태', (tester) async {
      await tester.pumpWidget(_wrap(const RankingStateView.empty()));
      expect(find.byKey(const Key('ranking-state-empty')), findsOneWidget);
      expect(find.text('표시할 스킬이 없습니다'), findsOneWidget);
      expect(find.byKey(const Key('ranking-state-loading')), findsNothing);
    });
  });
}
