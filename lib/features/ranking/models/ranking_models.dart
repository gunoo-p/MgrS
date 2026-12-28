/// 랭킹 보기 종류. Claude Skills Hub의 `sort` 값이다.
enum RankingView {
  stars('stars'),
  newest('newest');

  const RankingView(this.apiValue);

  final String apiValue;
}

final _segment = RegExp(r'^[A-Za-z0-9_.-]+$');
final _repo = RegExp(r'^[A-Za-z0-9_.-]+/[A-Za-z0-9_.-]+$');

/// Claude Skills Hub 스킬 하나.
class SkillRankItem {
  const SkillRankItem({
    required this.id,
    required this.slug,
    required this.name,
    required this.description,
    required this.source,
    required this.folder,
    required this.url,
    this.stars,
    this.category,
  });

  /// `저장소/폴더명`. 설치 기록과 업데이트 확인에 쓴다.
  final String id;

  /// 스킬 폴더 이름. 설치 폴더 이름이 된다.
  final String slug;
  final String name;
  final String description;

  /// GitHub 저장소 `owner/repo`.
  final String source;

  /// 저장소 안 스킬 폴더. `''`이면 Hub가 저장소 첫 화면 주소를 준 것이다.
  final String folder;

  /// GitHub 주소.
  final String url;
  final int? stars;

  /// Hub 카테고리 값 그대로. 없으면 null.
  final String? category;

  factory SkillRankItem.fromJson(Object? json) {
    final map = _asMap(json, '스킬');
    final source = _asMap(map['source'], 'source');
    final repo = _string(source, 'repo');
    final url = _string(source, 'url');
    if (!_repo.hasMatch(repo)) {
      throw const FormatException('저장소 이름이 올바르지 않습니다.');
    }
    final name = _string(map, 'name');
    final home = 'https://github.com/$repo';
    final String folder;
    if (url.toLowerCase() == home.toLowerCase()) {
      folder = '';
    } else if (url.toLowerCase().startsWith('$home/tree/head/'.toLowerCase())) {
      try {
        folder = Uri.decodeComponent(url.substring('$home/tree/HEAD/'.length));
      } on ArgumentError {
        throw const FormatException('GitHub 주소의 인코딩이 올바르지 않습니다.');
      }
    } else {
      throw const FormatException('GitHub 주소가 아닙니다.');
    }
    final slug = folder.isEmpty ? name : folder.split('/').last;
    bool bad(String p) => !_segment.hasMatch(p) || p == '.' || p == '..';
    if (bad(slug) || (folder.isNotEmpty && folder.split('/').any(bad))) {
      throw const FormatException('스킬 폴더 이름이 올바르지 않습니다.');
    }
    final description = map['description'];
    return SkillRankItem(
      id: '$repo/$slug',
      slug: slug,
      name: name,
      description: description is String ? description : '',
      source: repo,
      folder: folder,
      url: url,
      stars: _optInt(map, 'stars'),
      category: _optString(map, 'category'),
    );
  }
}

/// 한 번 불러온 분량.
class RankingPage {
  const RankingPage({
    required this.items,
    required this.total,
    required this.nextOffset,
    required this.hasMore,
  });

  final List<SkillRankItem> items;
  final int total;

  /// 다음에 부를 offset. 건너뛴 항목도 센다.
  final int nextOffset;
  final bool hasMore;

  /// 형식이 틀린 항목과 이미 나온 id는 건너뛴다.
  factory RankingPage.fromJson(Object? json, int offset) {
    final map = _asMap(json, '응답');
    final results = map['results'];
    if (results is! List) throw const FormatException('results 는 목록이어야 합니다.');
    final total = _int(map, 'total');
    final seen = <String>{};
    final items = <SkillRankItem>[];
    for (final r in results) {
      try {
        final item = SkillRankItem.fromJson(r);
        if (seen.add(item.id)) items.add(item);
      } on FormatException {
        // 한 항목이 깨져도 나머지는 보인다.
      }
    }
    final next = offset + results.length;
    return RankingPage(
      items: items,
      total: total,
      nextOffset: next,
      hasMore: results.isNotEmpty && next < total,
    );
  }
}

/// 스킬에 든 파일 하나. [contents] 가 null 이면 텍스트가 아니어서 설치하지 않는 파일(그림·링크 등)이다.
class SkillFile {
  const SkillFile({required this.path, required this.contents});

  final String path;
  final String? contents;
}

/// 스킬 상세. GitHub에서 받은 파일이다.
class SkillDetail {
  const SkillDetail({
    required this.id,
    required this.source,
    required this.slug,
    required this.files,
    this.hash,
    this.folder,
  });

  final String id;
  final String source;
  final String slug;
  final List<SkillFile> files;

  /// 스킬 내용 해시. 없으면 null이고 업데이트 확인은 파일 내용으로 한다.
  final String? hash;

  /// 저장소 안 스킬 폴더(`''`은 루트). 설치 기록에 남겨 업데이트 때 같은 폴더를 받는다.
  final String? folder;

  /// SKILL.md 본문. 없으면 null.
  String? get skillMd {
    for (final file in files) {
      if (file.path.toLowerCase() == 'skill.md') return file.contents;
    }
    return null;
  }
}

Map<String, Object?> _asMap(Object? json, String label) {
  if (json is! Map<String, Object?>) {
    throw FormatException('$label 형식이 올바르지 않습니다.');
  }
  return json;
}

String _string(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is! String) {
    throw FormatException('$key 는 문자열이어야 합니다.');
  }
  return value;
}

int _int(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value is! int) {
    throw FormatException('$key 는 정수여야 합니다.');
  }
  return value;
}

String? _optString(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is! String) {
    throw FormatException('$key 는 문자열이어야 합니다.');
  }
  return value;
}

int? _optInt(Map<String, Object?> map, String key) {
  final value = map[key];
  if (value == null) return null;
  if (value is! int) {
    throw FormatException('$key 는 정수여야 합니다.');
  }
  return value;
}
