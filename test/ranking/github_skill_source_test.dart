import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:skill_gui/features/ranking/data/github_skill_source.dart';
import 'package:skill_gui/features/ranking/data/ranking_api_client.dart';

/// 테스트용 가짜 저장소. 파일 내용에서 목록을 만든다.
class _Repo {
  _Repo(Map<String, String> files)
    : files = {for (final e in files.entries) e.key: utf8.encode(e.value)};

  final Map<String, List<int>> files;
  final Map<String, String> modes = {};
  final Map<String, int> sizes = {};
  final Set<String> missing = {};
  final List<Uri> trees = [];
  final List<Uri> raws = [];
  bool truncated = false;
  int treeStatus = 200;

  Future<({int status, List<int> bytes})> get(Uri uri) async {
    if (uri.host == 'api.github.com') {
      trees.add(uri);
      return (
        status: treeStatus,
        bytes: utf8.encode(
          jsonEncode({
            'truncated': truncated,
            'tree': [
              for (final e in files.entries)
                {
                  'path': e.key,
                  'type': 'blob',
                  'mode': modes[e.key] ?? '100644',
                  'size': sizes[e.key] ?? e.value.length,
                },
            ],
          }),
        ),
      );
    }
    expect(uri.host, 'raw.githubusercontent.com');
    raws.add(uri);
    final path = uri.pathSegments.skip(3).join('/');
    if (missing.contains(path)) return (status: 404, bytes: <int>[]);
    return (status: 200, bytes: files[path]!);
  }
}

String _md(String name) => '---\nname: $name\ndescription: d\n---\n본문';

Matcher _fails([String text = '']) => throwsA(
  isA<RankingApiException>().having(
    (e) => e.message,
    'message',
    contains(text),
  ),
);

void main() {
  test('폴더 스킬은 그 폴더 파일만 상대 경로로 받는다', () async {
    final repo = _Repo({
      'skills/pdf/SKILL.md': _md('pdf'),
      'skills/pdf/a/b #1.md': 'b',
      'skills/other/SKILL.md': _md('other'),
    });
    final d = await GithubSkillSource(httpGet: repo.get)
        .fetch('o/r/pdf', folder: 'skills/pdf');
    expect(d.files.map((f) => f.path), ['SKILL.md', 'a/b #1.md']);
    expect(d.files.last.contents, 'b');
    expect((d.id, d.source, d.slug, d.hash), ('o/r/pdf', 'o/r', 'pdf', null));
    expect(d.folder, 'skills/pdf');
    expect(repo.trees.single.path, '/repos/o/r/git/trees/HEAD');
    expect(repo.trees.single.queryParameters, {'recursive': '1'});
  });

  test('10분 안에는 목록을 다시 받지 않는다', () async {
    final repo = _Repo({'x/SKILL.md': _md('x')});
    var now = DateTime(2026);
    final source = GithubSkillSource(httpGet: repo.get, now: () => now);
    await Future.wait([source.fetch('o/r/x'), source.fetch('o/r/x')]);
    expect(repo.trees, hasLength(1));
    now = now.add(const Duration(minutes: 11));
    await source.fetch('o/r/x');
    expect(repo.trees, hasLength(2));
  });

  test('목록 실패는 기억하지 않는다', () async {
    final repo = _Repo({'x/SKILL.md': _md('x')})..treeStatus = 500;
    final source = GithubSkillSource(httpGet: repo.get);
    await expectLater(source.fetch('o/r/x'), _fails());
    repo.treeStatus = 200;
    expect((await source.fetch('o/r/x')).slug, 'x');
  });

  test('첫 화면 주소는 루트 SKILL.md를 쓰고 없으면 같은 이름 폴더를 찾는다', () async {
    final root = _Repo({'SKILL.md': _md('x'), 'docs/a.md': 'a'});
    final d = await GithubSkillSource(httpGet: root.get)
        .fetch('o/r/x', folder: '');
    expect(d.files.map((f) => f.path), ['SKILL.md', 'docs/a.md']);
    expect(d.folder, '');

    final nested = _Repo({'skills/x/SKILL.md': _md('x')});
    final n = await GithubSkillSource(httpGet: nested.get)
        .fetch('o/r/x', folder: '');
    expect(n.files.single.path, 'SKILL.md');
  });

  test('같은 이름 폴더가 둘이면 실패한다', () async {
    final repo = _Repo({
      'skills/x/SKILL.md': _md('x'),
      '.claude/skills/x/SKILL.md': _md('x'),
    });
    await expectLater(
      GithubSkillSource(httpGet: repo.get).fetch('o/r/x'),
      _fails(),
    );
    expect(repo.raws, isEmpty);
  });

  test('기록으로 찾을 때 루트 SKILL.md 이름이 다르면 실패한다', () async {
    final repo = _Repo({'SKILL.md': _md('other')});
    await expectLater(
      GithubSkillSource(httpGet: repo.get).fetch('o/r/x'),
      _fails(),
    );
  });

  test('기록으로 찾을 때 루트 SKILL.md 이름이 같으면 받는다', () async {
    final repo = _Repo({'SKILL.md': _md('x')});
    expect(
      (await GithubSkillSource(httpGet: repo.get).fetch('o/r/x')).skillMd,
      _md('x'),
    );
  });

  test('파일 하나가 404면 실패한다', () async {
    final repo = _Repo({'x/SKILL.md': _md('x'), 'x/a.md': 'a'})
      ..missing.add('x/a.md');
    await expectLater(
      GithubSkillSource(httpGet: repo.get).fetch('o/r/x'),
      _fails('a.md'),
    );
  });

  test('크기가 다르면 실패한다', () async {
    final repo = _Repo({'x/SKILL.md': _md('x')})..sizes['x/SKILL.md'] = 3;
    await expectLater(
      GithubSkillSource(httpGet: repo.get).fetch('o/r/x'),
      _fails('SKILL.md'),
    );
  });

  test('truncated 목록이면 실패한다', () async {
    final repo = _Repo({'x/SKILL.md': _md('x')})..truncated = true;
    await expectLater(
      GithubSkillSource(httpGet: repo.get).fetch('o/r/x'),
      _fails(),
    );
  });

  for (final status in [403, 429]) {
    test('$status 는 한도 안내를 보인다', () async {
      final repo = _Repo({'x/SKILL.md': _md('x')})..treeStatus = status;
      await expectLater(
        GithubSkillSource(httpGet: repo.get).fetch('o/r/x'),
        _fails('GitHub 요청 한도'),
      );
    });
  }

  test('심볼릭 링크와 UTF-8이 아닌 파일은 contents가 null이다', () async {
    final repo = _Repo({
      'x/SKILL.md': _md('x'),
      'x/link': '../y',
      'x/p.png': '',
    });
    repo.files['x/p.png'] = [0xff, 0xfe, 0x00];
    repo.modes['x/link'] = '120000';
    final d = await GithubSkillSource(httpGet: repo.get).fetch('o/r/x');
    expect(
      {for (final f in d.files) f.path: f.contents},
      {'SKILL.md': _md('x'), 'link': null, 'p.png': null},
    );
  });

  test('파일 수와 크기 상한을 넘으면 파일을 받지 않고 실패한다', () async {
    final many = _Repo({
      'x/SKILL.md': _md('x'),
      for (var i = 0; i < 200; i++) 'x/$i.md': 'a',
    });
    final big = _Repo({'x/SKILL.md': _md('x')})
      ..sizes['x/SKILL.md'] = 2 * 1024 * 1024 + 1;
    final total = _Repo({
      for (var i = 0; i < 6; i++) 'x/$i.md': 'a',
      'x/SKILL.md': '',
    });
    for (var i = 0; i < 6; i++) {
      total.sizes['x/$i.md'] = 2 * 1024 * 1024;
    }
    for (final repo in [many, big, total]) {
      await expectLater(
        GithubSkillSource(httpGet: repo.get).fetch('o/r/x'),
        _fails(),
      );
      expect(repo.raws, isEmpty);
    }
  });

  test('잘못된 id와 folder를 거절한다', () async {
    final repo = _Repo({});
    final source = GithubSkillSource(httpGet: repo.get);
    for (final id in ['o/r', 'o/../x', 'open.feishu.cn/x', 'o/r/a b']) {
      await expectLater(source.fetch(id), _fails());
    }
    for (final folder in ['../x', 'a//b', '/a']) {
      await expectLater(source.fetch('o/r/x', folder: folder), _fails());
    }
    expect(repo.trees, isEmpty);
  });
}
