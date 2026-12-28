import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skill_gui/features/ranking/data/ranking_api_client.dart';
import 'package:skill_gui/features/scan/skill.dart';
import 'package:skill_gui/features/skill_analysis/skill_analysis.dart';
import 'package:skill_gui/features/skill_analysis/skill_analysis_cache.dart';
import 'package:skill_gui/features/skill_analysis/skill_analysis_store.dart';
import 'package:skill_gui/features/ranking/ranking_screen.dart';
import 'package:skill_gui/features/ranking/widgets/category_list.dart';

import 'hub_fakes.dart';

Future<void> _pump(WidgetTester tester, RankingApiClient client) async {
  tester.view.physicalSize = const Size(1400, 1400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(MaterialApp(home: RankingScreen(client: client)));
  await tester.pumpAndSettle();
}

RankingHttpResponse _ok(List<String> names, {int total = 99}) =>
    RankingHttpResponse(
      200,
      hubBody([for (final n in names) hubItem(n)], total: total),
    );

void main() {
  testWidgets('처음에 스타 순서 첫 페이지를 불러오고 원문 설명을 보인다', (tester) async {
    final log = <Uri>[];
    await _pump(
      tester,
      hubClient((_) => _ok(['가짜A', '가짜B'], total: 2), log: log),
    );
    expect(log.single.queryParameters['sort'], 'stars');
    expect(log.single.queryParameters['offset'], '0');
    expect(find.text('가짜A'), findsOneWidget);
    expect(find.text('가짜A 설명'), findsOneWidget);
    expect(find.text('★ 10'), findsNWidgets(2));
    expect(find.byKey(const Key('ranking-tile-installs')), findsNothing);
    expect(find.text('트렌딩'), findsNothing);
  });

  testWidgets('최신 탭을 누르면 newest로 불러온다', (tester) async {
    final log = <Uri>[];
    await _pump(
      tester,
      hubClient(
        (uri) => _ok(['${uri.queryParameters['sort']}-항목'], total: 1),
        log: log,
      ),
    );
    await tester.tap(find.byKey(const Key('ranking-tab-newest')));
    await tester.pumpAndSettle();
    expect(log.last.queryParameters['sort'], 'newest');
    expect(find.text('newest-항목'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ranking-tab-stars')));
    await tester.pumpAndSettle();
    // 이미 불러온 탭은 다시 부르지 않는다.
    expect(log, hasLength(2));
    expect(find.text('stars-항목'), findsOneWidget);
  });

  testWidgets('더 보기는 nextOffset부터 이어 붙인다', (tester) async {
    final log = <Uri>[];
    await _pump(
      tester,
      hubClient((uri) {
        final offset = int.parse(uri.queryParameters['offset']!);
        return RankingHttpResponse(
          200,
          hubBody([hubItem('가짜$offset')], total: 2, offset: offset),
        );
      }, log: log),
    );
    await tester.tap(find.byKey(const Key('ranking-next-page')));
    await tester.pumpAndSettle();
    expect(log.last.queryParameters['offset'], '1');
    expect(find.text('가짜0'), findsOneWidget);
    expect(find.text('가짜1'), findsOneWidget);
    expect(find.byKey(const Key('ranking-next-page')), findsNothing);
  });

  testWidgets('더 보기에서 이미 있는 항목은 다시 붙이지 않는다', (tester) async {
    await _pump(
      tester,
      hubClient((uri) {
        final offset = int.parse(uri.queryParameters['offset']!);
        return RankingHttpResponse(
          200,
          hubBody(
            offset == 0
                ? [hubItem('a'), hubItem('b')]
                : [hubItem('b'), hubItem('c')],
            total: 4,
            offset: offset,
          ),
        );
      }),
    );
    await tester.tap(find.byKey(const Key('ranking-next-page')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    for (final name in ['a', 'b', 'c']) {
      expect(find.text(name), findsOneWidget, reason: name);
    }
  });

  testWidgets('호출이 실패하면 오류를 보이고 다시 시도할 수 있다', (tester) async {
    var calls = 0;
    await _pump(
      tester,
      hubClient((_) {
        calls++;
        return calls == 1
            ? RankingHttpResponse(502, jsonEncode({'error': '가짜 오류'}))
            : _ok(['가짜A'], total: 1);
      }),
    );
    expect(find.text('가짜 오류'), findsOneWidget);
    await tester.tap(find.byKey(const Key('ranking-state-retry')));
    await tester.pumpAndSettle();
    expect(find.text('가짜A'), findsOneWidget);
  });

  testWidgets('목록이 비면 빈 상태를 보입니다', (tester) async {
    await _pump(tester, hubClient((_) => _ok([], total: 0)));
    expect(find.byKey(const Key('ranking-state-empty')), findsOneWidget);
  });

  testWidgets('다음 페이지 호출이 실패하면 기존 목록을 두고 오류를 보입니다', (tester) async {
    await _pump(
      tester,
      hubClient(
        (uri) => uri.queryParameters['offset'] == '0'
            ? _ok(['가짜A'], total: 5)
            : RankingHttpResponse(500, jsonEncode({'error': '가짜 오류'})),
      ),
    );
    await tester.tap(find.byKey(const Key('ranking-next-page')));
    await tester.pumpAndSettle();
    expect(find.text('가짜A'), findsOneWidget);
    expect(find.text('가짜 오류'), findsOneWidget);
  });

  testWidgets('검색창에 입력하면 검색 결과로 바뀌고 돌아갈 수 있습니다', (tester) async {
    final log = <Uri>[];
    await _pump(
      tester,
      hubClient(
        (uri) => uri.queryParameters.containsKey('q')
            ? _ok(['검색된-react'], total: 1)
            : _ok(['랭킹-항목'], total: 1),
        log: log,
      ),
    );
    await tester.enterText(
      find.byKey(const Key('ranking-search-field')),
      'react',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(log.last.queryParameters['q'], 'react');
    expect(find.text('검색된-react'), findsOneWidget);
    expect(find.text('"react" 검색 결과 1개'), findsOneWidget);

    await tester.tap(find.byKey(const Key('ranking-search-back')));
    await tester.pumpAndSettle();
    expect(find.text('랭킹-항목'), findsOneWidget);
  });

  testWidgets('검색어가 1자면 검색하지 않습니다', (tester) async {
    final log = <Uri>[];
    await _pump(tester, hubClient((_) => _ok(['가짜A'], total: 1), log: log));
    await tester.enterText(find.byKey(const Key('ranking-search-field')), 'r');
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    expect(log, hasLength(1));
  });

  testWidgets('카테고리를 고르면 그 카테고리로 다시 불러온다', (tester) async {
    final log = <Uri>[];
    await _pump(
      tester,
      hubClient(
        (uri) =>
            _ok(['${uri.queryParameters['category'] ?? '전체'}-항목'], total: 1),
        log: log,
      ),
    );
    final dotnet = find.byKey(const Key('ranking-category-dotnet'));
    final categories = find.descendant(
      of: find.byType(CategoryList),
      matching: find.byType(Scrollable),
    );
    await tester.scrollUntilVisible(dotnet, 300, scrollable: categories);
    await tester.tap(dotnet);
    await tester.pumpAndSettle();
    expect(log.last.queryParameters['category'], '.NET');
    expect(find.text('.NET-항목'), findsOneWidget);

    final all = find.byKey(const Key('ranking-category-all'));
    await tester.scrollUntilVisible(all, -300, scrollable: categories);
    await tester.tap(all);
    await tester.pumpAndSettle();
    expect(find.text('전체-항목'), findsOneWidget);
    expect(log, hasLength(2));
  });

  testWidgets('검색 중 카테고리를 바꾸면 같은 검색어로 다시 검색한다', (tester) async {
    final log = <Uri>[];
    await _pump(tester, hubClient((_) => _ok(['가짜A'], total: 1), log: log));
    await tester.enterText(
      find.byKey(const Key('ranking-search-field')),
      'react',
    );
    await tester.pump(const Duration(milliseconds: 500));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ranking-category-backend')));
    await tester.pumpAndSettle();
    expect(log.last.queryParameters, containsPair('q', 'react'));
    expect(log.last.queryParameters, containsPair('category', 'backend'));
  });

  testWidgets('카테고리를 바꾼 뒤 늦게 온 응답은 보이지 않는다', (tester) async {
    final slow = Completer<RankingHttpResponse>();
    await _pump(
      tester,
      RankingApiClient(
        httpGet: (uri) => switch (uri.queryParameters['category']) {
          'backend' => slow.future,
          final c => Future.value(_ok(['${c ?? '전체'}-항목'], total: 1)),
        },
      ),
    );
    await tester.tap(find.byKey(const Key('ranking-category-backend')));
    await tester.pump();
    await tester.tap(find.byKey(const Key('ranking-category-frontend')));
    await tester.pumpAndSettle();
    slow.complete(_ok(['늦은-항목'], total: 1));
    await tester.pumpAndSettle();
    expect(find.text('frontend-항목'), findsOneWidget);
    expect(find.text('늦은-항목'), findsNothing);
  });

  testWidgets('카테고리 배지는 라벨로, 모르는 값은 그대로, 없으면 숨긴다', (tester) async {
    await _pump(
      tester,
      hubClient(
        (_) => RankingHttpResponse(
          200,
          hubBody([
            hubItem('a', category: '.NET'),
            hubItem('b', category: 'mcp-server'),
            hubItem('c', category: null),
          ], total: 3),
        ),
      ),
    );
    final badges = find.byKey(const Key('ranking-tile-category'));
    expect(tester.widgetList<Widget>(badges).length, 2);
    expect(
      find.descendant(of: badges, matching: find.text('.NET')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: badges, matching: find.text('mcp-server')),
      findsOneWidget,
    );
  });

  testWidgets('분석 기능이 없으면 목록이 스킬 파일을 받지 않는다', (tester) async {
    final github = <Uri>[];
    final store = SkillAnalysisStore(cache: _NoCache());
    addTearDown(store.dispose);
    tester.view.physicalSize = const Size(1400, 1400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: RankingScreen(
          analysisStore: store,
          client: hubClient(
            (_) => _ok(['가짜A'], total: 1),
            github: fakeGithub(const {}, log: github),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('가짜A 설명'), findsOneWidget);
    expect(github, isEmpty);
  });
}

class _NoCache implements SkillAnalysisCache {
  @override
  Future<SkillAnalysis?> load(Skill skill) async => null;
  @override
  Future<void> save(Skill skill, SkillAnalysis analysis) async {}
}
