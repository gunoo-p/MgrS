import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skill_gui/features/ranking/data/ranking_api_client.dart';
import 'package:skill_gui/features/ranking/ranking_detail_page.dart';
import 'package:skill_gui/features/ranking/ranking_screen.dart';
import 'package:skill_gui/features/scan/skill.dart';
import 'package:skill_gui/ui/app_shell.dart';

import 'hub_fakes.dart';

RankingApiClient _client() => hubClient(
  (_) => RankingHttpResponse(
    200,
    hubBody([hubItem('fake-skill', folder: 'skills/fake-skill')], total: 1),
  ),
  github: fakeGithub({'skills/fake-skill/SKILL.md': '가짜 본문'}),
);

/// main.dart 처럼 바깥에서 AppShell 을 다시 그릴 수 있게 감싼다 (다시 스캔 흉내).
class _Host extends StatefulWidget {
  const _Host({required this.client});
  final RankingApiClient client;
  @override
  State<_Host> createState() => _HostState();
}

class _HostState extends State<_Host> {
  int scans = 0;
  final reset = ValueNotifier(0);
  void rescan() => setState(() => scans++);

  @override
  void dispose() {
    reset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AppShell(
    result: ScanResult(
      skills: [
        Skill(name: 'alpha-$scans', source: SkillSource.global, path: '/a'),
      ],
    ),
    onRescan: () async => rescan(),
    onTabSelected: (tab) {
      if (tab == AppTab.ranking) reset.value++;
    },
    ranking: RankingScreen(
      client: widget.client,
      onInstalled: rescan,
      reset: reset,
    ),
  );
}

void main() {
  Future<void> openDetail(WidgetTester t) async {
    t.view.physicalSize = const Size(1400, 1000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(home: _Host(client: _client())));
    await t.pumpAndSettle();
    await t.tap(find.text('랭킹'));
    await t.pumpAndSettle();
    await t.tap(find.text('fake-skill'));
    await t.pumpAndSettle();
    expect(find.byType(RankingDetailPage), findsOneWidget);
  }

  testWidgets('랭킹 탭을 다시 누르면 상세를 닫고 첫 탭으로 돌아간다', (t) async {
    await openDetail(t);
    await t.tap(find.text('내 스킬'));
    await t.pumpAndSettle();
    await t.tap(find.text('랭킹'));
    await t.pumpAndSettle();
    expect(find.byType(RankingDetailPage), findsNothing);
  });

  testWidgets('다시 스캔(설치 완료 후)이 일어나도 랭킹 상세가 그대로다', (t) async {
    await openDetail(t);
    t.state<_HostState>(find.byType(_Host)).rescan();
    await t.pumpAndSettle();
    expect(find.byType(RankingDetailPage), findsOneWidget);
  });
}
