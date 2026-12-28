import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:skill_gui/features/ranking/data/ranking_api_client.dart';
import 'package:skill_gui/features/ranking/install/install_history.dart';
import 'package:skill_gui/features/ranking/install/skill_installer.dart';
import 'package:skill_gui/features/ranking/models/ranking_models.dart';
import 'package:skill_gui/features/ranking/ranking_detail_page.dart';
import 'package:skill_gui/features/ranking/ranking_screen.dart';
import 'package:skill_gui/features/skill_analysis/ranking_analysis.dart';
import 'package:skill_gui/features/skill_analysis/skill_analysis.dart';
import 'package:skill_gui/features/skill_analysis/skill_analysis_cache.dart';
import 'package:skill_gui/features/skill_analysis/skill_analysis_store.dart';
import 'package:skill_gui/features/scan/skill.dart';

import 'hub_fakes.dart';
import 'terminal_panel_test.dart' show FakeRunner;

const _item = SkillRankItem(
  id: 'fake/repo/fake-skill',
  slug: 'fake-skill',
  name: 'fake-skill',
  description: '가짜 설명',
  source: 'fake/repo',
  folder: 'skills/fake-skill',
  url: 'https://github.com/fake/repo/tree/HEAD/skills/fake-skill',
  stars: 1234,
  category: 'backend',
);

RankingApiClient _client({List<Uri>? log}) => hubClient(
  (_) => RankingHttpResponse(
    200,
    hubBody([hubItem('fake-skill', folder: 'skills/fake-skill')], total: 1),
  ),
  github: fakeGithub({
    'skills/fake-skill/SKILL.md': '---\nname: fake-skill\n---\n가짜 본문',
    'skills/fake-skill/docs/a.md': '문서',
  }, log: log),
);

/// 누른 뒤 실제 파일 입출력(폴더 확인)이 끝나도록 잠깐 기다린다.
Future<void> _tapWithIo(WidgetTester tester, Finder finder) async {
  await tester.runAsync(() async {
    await tester.tap(finder);
    await tester.pump();
    await Future<void>.delayed(const Duration(milliseconds: 300));
  });
  await tester.pumpAndSettle();
}

void main() {
  late Directory home;
  setUp(() => home = Directory.systemTemp.createTempSync('detail-test'));
  tearDown(() => home.deleteSync(recursive: true));

  Future<void> pumpDetail(
    WidgetTester tester, {
    RankingApiClient? client,
    VoidCallback? onBack,
    VoidCallback? onInstalled,
    FakeRunner? runner,
    InstallHistory? history,
    bool installed = false,
    RankingAnalysis? analysis,
  }) async {
    tester.view.physicalSize = const Size(1200, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: RankingDetailPage(
            item: _item,
            client: client ?? _client(),
            installer: SkillInstaller(home: home.path),
            onBack: onBack ?? () {},
            onInstalled: onInstalled,
            runner: runner ?? FakeRunner(),
            history: history,
            installed: installed,
            analysis: analysis,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('개요·분석 항목을 보여 주고 SKILL.md 원문은 없습니다', (tester) async {
    final log = <Uri>[];
    final client = _client(log: log);
    final store = SkillAnalysisStore(
      cache: _NoCache(),
      analyze: (_) async => const SkillAnalysis(
        overview: '가짜 개요',
        summary: '짧게',
        whenToUse: ['이럴 때'],
        cautions: ['조심'],
        categories: ['devops'],
      ),
    );
    addTearDown(store.dispose);
    final analysis = RankingAnalysis(
      store: store,
      fetchDetail: (item) => client.fetchDetail(item.id, folder: item.folder),
    );
    addTearDown(analysis.dispose);
    await pumpDetail(tester, client: client, analysis: analysis);
    await tester.pumpAndSettle();
    expect(
      log.firstWhere((u) => u.host == 'api.github.com').path,
      '/repos/fake/repo/git/trees/HEAD',
    );
    expect(find.text('가짜 개요'), findsOneWidget);
    expect(find.text('이럴 때 사용'), findsOneWidget);
    expect(find.text('주의할 점'), findsOneWidget);
    // 개요 카드가 설치 카드보다 위에 있다.
    expect(
      tester.getTopLeft(find.byKey(const Key('ranking-overview-card'))).dy,
      lessThan(
        tester.getTopLeft(find.byKey(const Key('ranking-install-card'))).dy,
      ),
    );
    // 개요 아래 작은 GitHub 버튼. 내 스킬 버튼(44)보다 낮다.
    final github = find.byKey(const Key('ranking-github'));
    expect(find.text('GitHub로 가기'), findsOneWidget);
    expect(tester.getSize(github).height, lessThan(44));
    expect(
      tester.getTopLeft(github).dy,
      greaterThan(tester.getTopLeft(find.text('가짜 개요')).dy),
    );
    expect(find.textContaining('가짜 본문'), findsNothing);
    expect(find.text('docs/a.md'), findsNothing);
    expect(find.byKey(const Key('ranking-audit-card')), findsNothing);
    expect(find.textContaining('설치 1,234'), findsNothing);
  });

  testWidgets('분석이 없으면 준비 중 안내와 원문 설명을 보이고 다시 시도가 없다', (tester) async {
    final client = _client();
    final store = SkillAnalysisStore(cache: _NoCache());
    addTearDown(store.dispose);
    final analysis = RankingAnalysis(
      store: store,
      fetchDetail: (item) => client.fetchDetail(item.id, folder: item.folder),
    );
    addTearDown(analysis.dispose);
    await pumpDetail(tester, client: client, analysis: analysis);
    await tester.pumpAndSettle();
    expect(find.text(analysisNotReady), findsOneWidget);
    expect(find.text('가짜 설명'), findsOneWidget);
    expect(find.text('다시 시도'), findsNothing);
  });

  testWidgets('설치 확인창에 보안 점검 정보 없음이 보인다', (tester) async {
    await pumpDetail(tester);
    await _tapWithIo(tester, find.byKey(const Key('ranking-install')));
    expect(find.textContaining('보안 점검 정보 없음'), findsOneWidget);
    expect(find.text('docs/a.md'), findsNothing);
    expect(find.text('2개'), findsOneWidget);
  });

  testWidgets('직접 설치를 누르면 운영체제별 CLI 명령이 보이고 복사됩니다', (tester) async {
    final copied = <String>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          copied.add((call.arguments as Map)['text'] as String);
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );

    await pumpDetail(tester);
    expect(find.byKey(const Key('ranking-guide-card')), findsNothing);

    await tester.tap(find.byKey(const Key('ranking-direct-install')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('ranking-os-windows')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'npx.cmd skills add fake/repo `\n  --skill fake-skill `\n  -a claude-code -g',
      ),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const Key('ranking-os-macos')));
    await tester.tap(find.byKey(const Key('ranking-target-codex')));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'npx skills add fake/repo \\\n  --skill fake-skill \\\n  -a codex -g',
      ),
      findsOneWidget,
    );

    await tester.tap(
      find.descendant(
        of: find.byKey(const Key('ranking-command-macos')),
        matching: find.byKey(const Key('command-copy')),
      ),
    );
    await tester.pump();
    expect(copied, ['npx skills add fake/repo --skill fake-skill -a codex -g']);
    await tester.pump(const Duration(seconds: 3));
  });

  testWidgets('설치 버튼은 확인을 받고 Claude Code 폴더에 쓴다', (tester) async {
    var installed = 0;
    await pumpDetail(tester, onInstalled: () => installed++);

    await _tapWithIo(tester, find.byKey(const Key('ranking-install')));
    expect(find.text('스킬을 설치할까요?'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.byKey(const Key('ranking-install-confirm')));
      await tester.pump();
      // 파일 쓰기는 실제 입출력이라 잠깐 기다린다.
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();

    final skillMd = File(
      [
        home.path,
        '.claude',
        'skills',
        'fake-skill',
        'SKILL.md',
      ].join(Platform.pathSeparator),
    );
    expect(skillMd.existsSync(), isTrue);
    expect(installed, 1);
    expect(find.byKey(const Key('ranking-install-message')), findsOneWidget);
    expect(find.byKey(const Key('ranking-detail-installed')), findsOneWidget);
  });

  testWidgets('설치 확인에서 취소하면 아무것도 쓰지 않습니다', (tester) async {
    await pumpDetail(tester);
    await _tapWithIo(tester, find.byKey(const Key('ranking-install')));
    await tester.tap(find.text('취소'));
    await tester.pumpAndSettle();
    expect(Directory('${home.path}/.claude').existsSync(), isFalse);
  });

  testWidgets('지금 운영체제 명령의 실행 버튼이 터미널에서 설치 명령을 돌린다', (tester) async {
    final runner = FakeRunner();
    final history = InstallHistory();
    var installed = 0;
    await pumpDetail(
      tester,
      runner: runner,
      history: history,
      onInstalled: () => installed++,
    );
    await tester.tap(find.byKey(const Key('ranking-direct-install')));
    await tester.pumpAndSettle();

    final host = Platform.isWindows ? 'windows' : 'macos';
    final other = Platform.isWindows ? 'macos' : 'windows';
    await tester.tap(find.byKey(Key('ranking-os-$other')));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byKey(Key('ranking-command-$other')),
        matching: find.byKey(const Key('command-run')),
      ),
      findsNothing,
    );

    await tester.tap(find.byKey(Key('ranking-os-$host')));
    await tester.pumpAndSettle();
    final runButton = find.descendant(
      of: find.byKey(Key('ranking-command-$host')),
      matching: find.byKey(const Key('command-run')),
    );
    await tester.ensureVisible(runButton);
    await tester.tap(runButton);
    await tester.pump();
    final npx = Platform.isWindows ? 'npx.cmd' : 'npx';
    expect(runner.started, [
      '$npx skills add fake/repo --skill fake-skill -a claude-code -g',
    ]);

    expect(history.records.single.status, InstallStatus.running);
    expect(history.records.single.method, InstallMethod.cli);

    runner.commands.single.finish(0);
    await tester.pumpAndSettle();
    expect(history.records.single.status, InstallStatus.done);
    expect(installed, 1);
    expect(find.byKey(const Key('ranking-detail-installed')), findsOneWidget);
  });

  testWidgets('이미 설치된 스킬은 그 설치할 곳에서 설치 버튼을 숨긴다', (tester) async {
    await pumpDetail(tester, installed: true);
    expect(find.byKey(const Key('ranking-already-installed')), findsOneWidget);
    expect(find.byKey(const Key('ranking-install')), findsNothing);
    expect(find.byKey(const Key('ranking-direct-install')), findsNothing);

    // 내 스킬 스캔은 Claude Code 만 보므로 Codex 에는 설치할 수 있다.
    await tester.tap(find.byKey(const Key('ranking-target-codex')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ranking-install')), findsOneWidget);
  });

  testWidgets('설치할 곳에 같은 이름 폴더가 있으면 설치된 것으로 본다', (tester) async {
    Directory(
      [
        home.path,
        '.agents',
        'skills',
        'fake-skill',
      ].join(Platform.pathSeparator),
    ).createSync(recursive: true);
    await tester.runAsync(() async {
      await pumpDetail(tester);
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    // Claude Code 에는 없으므로 버튼이 보인다.
    expect(find.byKey(const Key('ranking-install')), findsOneWidget);
    await tester.tap(find.byKey(const Key('ranking-target-codex')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('ranking-already-installed')), findsOneWidget);
  });

  testWidgets('뒤로 버튼과 Esc 가 onBack 을 부른다', (tester) async {
    var back = 0;
    await pumpDetail(tester, onBack: () => back++);
    await tester.tap(find.byKey(const Key('ranking-detail-back')));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    expect(back, 2);
  });

  testWidgets('랭킹 타일을 누르면 상세로 가고 뒤로 오면 목록입니다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(body: RankingScreen(client: _client())),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('fake-skill'));
    await tester.pumpAndSettle();
    expect(find.byType(RankingDetailPage), findsOneWidget);

    await tester.tap(find.byKey(const Key('ranking-detail-back')));
    await tester.pumpAndSettle();
    expect(find.byType(RankingDetailPage), findsNothing);
    expect(find.text('fake-skill'), findsOneWidget);
  });
}

class _NoCache implements SkillAnalysisCache {
  @override
  Future<SkillAnalysis?> load(Skill skill) async => null;
  @override
  Future<void> save(Skill skill, SkillAnalysis analysis) async {}
}
