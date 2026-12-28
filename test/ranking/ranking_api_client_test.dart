import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:skill_gui/features/ranking/data/ranking_api_client.dart';
import 'package:skill_gui/features/ranking/models/ranking_models.dart';

import 'hub_fakes.dart';

final _errorBody = jsonEncode({'error': '가짜 오류'});

void main() {
  test('목록 주소에 type·sort·limit·offset·category를 보낸다', () async {
    final log = <Uri>[];
    final client = hubClient(
      (_) => RankingHttpResponse(200, hubBody([])),
      log: log,
    );
    await client.fetchPage(RankingView.stars, 100, category: 'dotnet');
    final uri = log.single;
    expect(
      '${uri.scheme}://${uri.host}${uri.path}',
      'https://claudeskills.info/api/v1/search',
    );
    expect(uri.queryParameters, {
      'type': 'skill',
      'sort': 'stars',
      'limit': '100',
      'offset': '100',
      'category': '.NET',
    });
    await client.fetchPage(RankingView.newest, 0);
    expect(log.last.queryParameters['sort'], 'newest');
    expect(log.last.queryParameters.containsKey('category'), isFalse);
  });

  test('검색 주소에 q와 offset 0을 보낸다', () async {
    final log = <Uri>[];
    final client = hubClient(
      (_) => RankingHttpResponse(200, hubBody([])),
      log: log,
    );
    await client.search('  react  ', category: 'frontend');
    expect(log.single.queryParameters, {
      'type': 'skill',
      'sort': 'stars',
      'limit': '100',
      'offset': '0',
      'q': 'react',
      'category': 'frontend',
    });
  });

  test('tree 주소와 첫 화면 주소를 해석한다', () async {
    final client = hubClient(
      (_) => RankingHttpResponse(
        200,
        hubBody([
          hubItem(
            'omarchy',
            repo: 'basecamp/omarchy',
            folder: 'default/omarchy-skill',
          ),
          hubItem('humanizer', repo: 'blader/humanizer', rootUrl: true),
          hubItem('space', folder: 'skills/a%20b'),
          hubItem('broken', folder: 'skills/%E0%A4%A'),
        ]),
      ),
    );
    final items = (await client.fetchPage(RankingView.stars, 0)).items;
    expect(items.map((i) => (i.id, i.slug, i.folder, i.source)), [
      (
        'basecamp/omarchy/omarchy-skill',
        'omarchy-skill',
        'default/omarchy-skill',
        'basecamp/omarchy',
      ),
      ('blader/humanizer/humanizer', 'humanizer', '', 'blader/humanizer'),
    ]);
    expect(items.first.name, 'omarchy');
    expect(items.first.description, 'omarchy 설명');
    expect(items.first.stars, 10);
    expect(items.first.category, 'backend');
    expect(
      items.first.url,
      'https://github.com/basecamp/omarchy/tree/HEAD/default/omarchy-skill',
    );
  });

  test('깨진 항목과 같은 id는 건너뛰고 nextOffset에는 센다', () async {
    final client = hubClient(
      (_) => RankingHttpResponse(
        200,
        hubBody(
          [
            hubItem('a'),
            {
              ...hubItem('b'),
              'source': {'repo': 'x/y', 'url': 'https://gitlab.com/x/y'},
            },
            hubItem('c', stars: null, category: null),
            hubItem('a'),
            {'name': 1},
          ],
          total: 7,
          offset: 2,
        ),
      ),
    );
    final page = await client.fetchPage(RankingView.stars, 2);
    expect(page.items.map((i) => i.name), ['a', 'c']);
    expect(page.items.last.stars, isNull);
    expect(page.items.last.category, isNull);
    expect(page.nextOffset, 7);
    expect(page.total, 7);
    expect(page.hasMore, isFalse);
  });

  test('결과가 비면 더 볼 것이 없다', () async {
    final client = hubClient(
      (_) => RankingHttpResponse(200, hubBody([], total: 50)),
    );
    expect((await client.fetchPage(RankingView.stars, 0)).hasMore, isFalse);
  });

  for (final status in [400, 429, 503, 502, 500]) {
    test('상태 $status 는 RankingApiException', () async {
      final client = hubClient((_) => RankingHttpResponse(status, _errorBody));
      await expectLater(
        client.fetchPage(RankingView.stars, 0),
        throwsA(
          isA<RankingApiException>()
              .having((e) => e.statusCode, 'statusCode', status)
              .having((e) => e.message, 'message', isNotEmpty),
        ),
      );
    });
  }

  test('200 이어도 본문 형식이 틀리면 RankingApiException', () async {
    for (final body in ['[]', 'not json', '{"results": 1}']) {
      final client = hubClient((_) => RankingHttpResponse(200, body));
      await expectLater(
        client.fetchPage(RankingView.stars, 0),
        throwsA(isA<RankingApiException>()),
      );
    }
  });

  test('네트워크 오류는 Hub 연결 안내를 보인다', () async {
    final client = RankingApiClient(
      httpGet: (_) async => throw const SocketException('가짜 연결 실패'),
    );
    await expectLater(
      client.fetchPage(RankingView.stars, 0),
      throwsA(
        isA<RankingApiException>()
            .having((e) => e.statusCode, 'statusCode', 0)
            .having(
              (e) => e.message,
              'message',
              'Claude Skills Hub에 연결하지 못했습니다. 인터넷 연결을 확인해 주세요.',
            ),
      ),
    );
  });

  test('상세는 GitHub에서 폴더 파일을 받는다', () async {
    final client = hubClient(
      (_) => RankingHttpResponse(200, hubBody([])),
      github: fakeGithub({'skills/pdf/SKILL.md': '---\nname: pdf\n---\n본문'}),
    );
    final detail = await client.fetchDetail('o/r/pdf', folder: 'skills/pdf');
    expect(detail.skillMd, contains('본문'));
  });
}
