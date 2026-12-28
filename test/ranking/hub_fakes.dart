import 'dart:convert';

import 'package:skill_gui/features/ranking/data/github_skill_source.dart';
import 'package:skill_gui/features/ranking/data/ranking_api_client.dart';

// 테스트용 가짜 Claude Skills Hub·GitHub 응답. 실제 수치가 아니다.

/// Hub 검색 결과 항목 하나. [rootUrl]이면 저장소 첫 화면 주소다.
/// 폴더 기본값은 이름의 코드값으로 만든다(한글 이름은 폴더 이름 형식에 맞지 않는다).
Map<String, Object?> hubItem(
  String name, {
  String repo = 'fake/repo',
  String? folder,
  bool rootUrl = false,
  Object? stars = 10,
  Object? category = 'backend',
}) => {
  'slug': 'hub-$name',
  'name': name,
  'description': '$name 설명',
  'category': category,
  'type': 'skill',
  'stars': stars,
  'source': {
    'repo': repo,
    'url': rootUrl
        ? 'https://github.com/$repo'
        : 'https://github.com/$repo/tree/HEAD/${folder ?? 'skills/s${name.codeUnits.join('-')}'}',
  },
};

String hubBody(
  List<Map<String, Object?>> items, {
  int total = 99,
  int offset = 0,
}) => jsonEncode({
  'total': total,
  'limit': 100,
  'offset': offset,
  'results': items,
});

/// 파일 경로 → 내용으로 만든 가짜 GitHub 저장소 하나.
GithubSkillSource fakeGithub(Map<String, String> files, {List<Uri>? log}) =>
    GithubSkillSource(
      httpGet: (uri) async {
        log?.add(uri);
        if (uri.host == 'api.github.com') {
          return (
            status: 200,
            bytes: utf8.encode(
              jsonEncode({
                'truncated': false,
                'tree': [
                  for (final e in files.entries)
                    {
                      'path': e.key,
                      'type': 'blob',
                      'mode': '100644',
                      'size': utf8.encode(e.value).length,
                    },
                ],
              }),
            ),
          );
        }
        final path = uri.pathSegments.skip(3).join('/');
        final body = files[path];
        return body == null
            ? (status: 404, bytes: <int>[])
            : (status: 200, bytes: utf8.encode(body));
      },
    );

/// Hub 요청은 [respond]로 답하고 [log]에 남기는 클라이언트.
RankingApiClient hubClient(
  RankingHttpResponse Function(Uri uri) respond, {
  List<Uri>? log,
  GithubSkillSource? github,
}) => RankingApiClient(
  httpGet: (uri) async {
    log?.add(uri);
    return respond(uri);
  },
  github: github ?? fakeGithub(const {}),
);
