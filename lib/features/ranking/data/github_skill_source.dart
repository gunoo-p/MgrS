import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../scan/frontmatter.dart';
import '../models/ranking_models.dart';
import 'ranking_api_client.dart';

typedef GithubHttpGet = Future<({int status, List<int> bytes})> Function(
  Uri uri,
);

const _treeHost = 'api.github.com';
const _mib = 1024 * 1024;
const _maxTreeBytes = 20 * _mib;
const _maxFileBytes = 2 * _mib;
const _maxTotalBytes = 10 * _mib;
const _maxFiles = 200;
const _concurrency = 6;
const _treeLife = Duration(minutes: 10);

final _segment = RegExp(r'^[A-Za-z0-9_.-]+$');

/// 기본 HTTP 구현. 상한을 넘는 응답은 읽다가 멈춘다.
Future<({int status, List<int> bytes})> defaultGithubHttpGet(Uri uri) async {
  final limit = uri.host == _treeHost ? _maxTreeBytes : _maxFileBytes;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    return await () async {
      final request = await client.getUrl(uri);
      // GitHub API는 User-Agent가 없으면 거절한다.
      request.headers.set(HttpHeaders.userAgentHeader, 'skill-gui');
      final response = await request.close();
      final bytes = <int>[];
      await for (final chunk in response) {
        bytes.addAll(chunk);
        if (bytes.length > limit) {
          throw const RankingApiException(0, 'GitHub에서 받은 내용이 너무 큽니다.');
        }
      }
      return (status: response.statusCode, bytes: bytes);
    }().timeout(const Duration(seconds: 20));
  } finally {
    client.close(force: true);
  }
}

typedef _Entry = ({String path, int size, bool link});

/// GitHub 저장소에서 스킬 하나의 파일을 받는다.
///
/// 일부라도 받지 못하면 실패한다. 빠진 채로 설치되면 안 되기 때문이다.
class GithubSkillSource {
  GithubSkillSource({GithubHttpGet? httpGet, DateTime Function()? now})
    : _httpGet = httpGet ?? defaultGithubHttpGet,
      _now = now ?? DateTime.now;

  final GithubHttpGet _httpGet;
  final DateTime Function() _now;
  final Map<String, ({DateTime at, Future<List<_Entry>> tree})> _trees = {};

  /// [id]는 `owner/repo/slug`. [folder]가 `''`이면 저장소 첫 화면 주소,
  /// null이면 설치 기록처럼 폴더를 모르는 경우다.
  Future<SkillDetail> fetch(String id, {String? folder}) async {
    final parts = id.split('/');
    final folderParts = folder == null || folder.isEmpty
        ? const <String>[]
        : folder.split('/');
    if (parts.length != 3 ||
        parts.any((p) => !_segment.hasMatch(p) || p == '.' || p == '..') ||
        folderParts.any((p) => p.isEmpty || p == '.' || p == '..')) {
      throw const RankingApiException(0, 'GitHub 저장소에서 찾을 수 없는 스킬 주소입니다.');
    }
    final repo = '${parts[0]}/${parts[1]}';
    final slug = parts[2];

    final tree = await _tree(repo);
    final dir = await _locate(repo, slug, folder, tree);
    final prefix = dir.isEmpty ? '' : '$dir/';
    final entries = [
      for (final e in tree)
        if (e.path.startsWith(prefix)) e,
    ];
    _checkLimits(entries);

    final contents = List<String?>.filled(entries.length, null);
    var next = 0;
    Future<void> worker() async {
      while (next < entries.length) {
        final i = next++;
        if (!entries[i].link) contents[i] = await _text(repo, entries[i]);
      }
    }

    await Future.wait([
      for (var i = 0; i < _concurrency; i++) worker(),
    ], eagerError: true);
    return SkillDetail(
      id: id,
      source: repo,
      slug: slug,
      folder: dir,
      files: [
        for (final (i, e) in entries.indexed)
          SkillFile(
            path: e.path.substring(prefix.length),
            contents: contents[i],
          ),
      ],
    );
  }

  Future<String> _locate(
    String repo,
    String slug,
    String? folder,
    List<_Entry> tree,
  ) async {
    final root = tree.where((e) => e.path == 'SKILL.md').firstOrNull;
    if (folder != null && folder.isNotEmpty) {
      if (tree.any((e) => e.path == '$folder/SKILL.md')) return folder;
      throw const RankingApiException(0, 'GitHub 저장소에서 스킬 폴더를 찾지 못했습니다.');
    }
    if (folder != null && root != null) return '';
    final dirs = [
      for (final e in tree)
        if (e.path == '$slug/SKILL.md' || e.path.endsWith('/$slug/SKILL.md'))
          e.path.substring(0, e.path.length - '/SKILL.md'.length),
    ];
    if (dirs.length == 1) return dirs.single;
    // 이름을 대조하지 않으면 루트의 다른 스킬로 설치본을 덮어쓸 수 있다.
    if (dirs.isEmpty && root != null && !root.link) {
      _checkLimits([root]);
      try {
        if (parseFrontmatter(await _text(repo, root) ?? '').name == slug) {
          return '';
        }
      } on FormatException {
        // 이름을 알 수 없으면 못 찾은 것으로 본다.
      }
    }
    throw RankingApiException(
      0,
      dirs.isEmpty
          ? 'GitHub 저장소에서 스킬 폴더를 찾지 못했습니다.'
          : '같은 이름의 스킬 폴더가 여러 개라 정할 수 없습니다. GitHub에서 확인해 주세요.',
    );
  }

  void _checkLimits(List<_Entry> entries) {
    final total = entries.fold(0, (sum, e) => sum + e.size);
    if (entries.length > _maxFiles ||
        total > _maxTotalBytes ||
        entries.any((e) => e.size > _maxFileBytes)) {
      throw const RankingApiException(
        0,
        '스킬 파일이 너무 많거나 커서 받지 않았습니다. GitHub에서 확인해 주세요.',
      );
    }
  }

  Future<List<_Entry>> _tree(String repo) {
    final hit = _trees[repo];
    if (hit != null && _now().difference(hit.at) < _treeLife) return hit.tree;
    final tree = _loadTree(repo);
    _trees[repo] = (at: _now(), tree: tree);
    tree.then<void>(
      (_) {},
      onError: (Object _) {
        if (identical(_trees[repo]?.tree, tree)) _trees.remove(repo);
      },
    );
    return tree;
  }

  Future<List<_Entry>> _loadTree(String repo) async {
    final bytes = await _get(
      Uri.https(_treeHost, '/repos/$repo/git/trees/HEAD', {'recursive': '1'}),
      '파일 목록',
    );
    try {
      final json = jsonDecode(utf8.decode(bytes)) as Map;
      if (json['truncated'] == true) {
        throw const RankingApiException(
          0,
          '저장소가 너무 커서 파일 목록을 다 받지 못했습니다. GitHub에서 확인해 주세요.',
        );
      }
      return [
        for (final e in json['tree'] as List)
          if (e['type'] == 'blob')
            (
              path: e['path'] as String,
              size: e['size'] as int,
              link: e['mode'] == '120000',
            ),
      ];
    } on FormatException {
      throw const RankingApiException(0, 'GitHub 파일 목록 형식이 올바르지 않습니다.');
    } on TypeError {
      throw const RankingApiException(0, 'GitHub 파일 목록 형식이 올바르지 않습니다.');
    }
  }

  /// 텍스트가 아니면 null.
  Future<String?> _text(String repo, _Entry e) async {
    final bytes = await _get(
      Uri(
        scheme: 'https',
        host: 'raw.githubusercontent.com',
        pathSegments: [...repo.split('/'), 'HEAD', ...e.path.split('/')],
      ),
      e.path,
    );
    if (bytes.length != e.size) {
      throw RankingApiException(
        0,
        '${e.path}의 크기가 파일 목록과 다릅니다. 잠시 뒤 다시 시도해 주세요.',
      );
    }
    try {
      return utf8.decode(bytes);
    } on FormatException {
      return null;
    }
  }

  Future<List<int>> _get(Uri uri, String what) async {
    final ({int status, List<int> bytes}) r;
    try {
      r = await _httpGet(uri);
    } on TimeoutException {
      throw const RankingApiException(
        0,
        'GitHub 응답이 너무 늦습니다. 잠시 뒤 다시 시도해 주세요.',
      );
    } on IOException {
      throw const RankingApiException(
        0,
        'GitHub에 연결하지 못했습니다. 인터넷 연결을 확인해 주세요.',
      );
    }
    if (r.status == 200) return r.bytes;
    throw RankingApiException(
      r.status,
      r.status == 403 || r.status == 429
          ? 'GitHub 요청 한도에 걸렸습니다. 최대 1시간 뒤 다시 시도해 주세요.'
          : 'GitHub에서 $what 받기에 실패했습니다 (상태 ${r.status}).',
    );
  }
}
