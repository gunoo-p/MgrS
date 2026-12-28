import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../../skill_analysis/skill_categories.dart';
import '../models/ranking_models.dart';
import 'github_skill_source.dart';

/// HTTP 응답 중 클라이언트가 쓰는 부분.
class RankingHttpResponse {
  const RankingHttpResponse(this.statusCode, this.body);

  final int statusCode;
  final String body;
}

typedef RankingHttpGet = Future<RankingHttpResponse> Function(Uri uri);

/// 랭킹 요청 실패. 네트워크 오류는 statusCode 0 이다.
class RankingApiException implements Exception {
  const RankingApiException(this.statusCode, this.message);

  final int statusCode;
  final String message;

  @override
  String toString() => 'RankingApiException($statusCode): $message';
}

/// 기본 HTTP 구현. dart:io HttpClient 를 쓴다.
Future<RankingHttpResponse> defaultRankingHttpGet(Uri uri) async {
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  try {
    final request = await client.getUrl(uri);
    request.headers.set(HttpHeaders.acceptHeader, 'application/json');
    final response = await request.close().timeout(const Duration(seconds: 20));
    final body = await response.transform(utf8.decoder).join();
    return RankingHttpResponse(response.statusCode, body);
  } finally {
    client.close(force: true);
  }
}

/// Claude Skills Hub 목록·검색과 GitHub 상세를 함께 다룬다.
class RankingApiClient {
  RankingApiClient({RankingHttpGet? httpGet, GithubSkillSource? github})
    : _httpGet = httpGet ?? defaultRankingHttpGet,
      _github = github ?? GithubSkillSource();

  final RankingHttpGet _httpGet;
  final GithubSkillSource _github;

  /// Hub가 한 번에 주는 최대 개수.
  static const int pageSize = 100;

  Uri _uri(RankingView view, int offset, {String? query, String? category}) =>
      Uri.https('claudeskills.info', '/api/v1/search', {
        'type': 'skill',
        'sort': view.apiValue,
        'limit': '$pageSize',
        'offset': '$offset',
        'q': ?query,
        if (category != null) 'category': hubCategory(category),
      });

  /// [category]는 `skillCategories`의 slug.
  Future<RankingPage> fetchPage(
    RankingView view,
    int offset, {
    String? category,
  }) => _getJson(
    _uri(view, offset, category: category),
    (json) => RankingPage.fromJson(json, offset),
  );

  /// 스타 순 첫 [pageSize]개.
  Future<RankingPage> search(String query, {String? category}) => _getJson(
    _uri(RankingView.stars, 0, query: query.trim(), category: category),
    (json) => RankingPage.fromJson(json, 0),
  );

  /// GitHub에서 파일을 받는다. [folder]는 [SkillRankItem.folder].
  Future<SkillDetail> fetchDetail(String id, {String? folder}) =>
      _github.fetch(id, folder: folder);

  Future<T> _getJson<T>(Uri uri, T Function(Object?) parse) async {
    final RankingHttpResponse response;
    try {
      response = await _httpGet(uri);
    } on RankingApiException {
      rethrow;
    } on TimeoutException {
      throw const RankingApiException(0, '응답이 너무 늦습니다. 잠시 뒤 다시 시도하면 됩니다.');
    } on IOException {
      throw const RankingApiException(
        0,
        'Claude Skills Hub에 연결하지 못했습니다. 인터넷 연결을 확인해 주세요.',
      );
    }

    final status = response.statusCode;
    if (status == 200) {
      try {
        return parse(jsonDecode(response.body));
      } on FormatException catch (e) {
        throw RankingApiException(status, '응답 형식이 올바르지 않습니다: ${e.message}');
      } on TypeError {
        throw RankingApiException(status, '응답 형식이 올바르지 않습니다.');
      }
    }
    throw RankingApiException(status, _messageFor(status, response.body));
  }

  String _messageFor(int status, String body) {
    if (status == 429) return '요청이 너무 많습니다. 잠시 뒤 다시 시도하면 됩니다.';
    if (status == 503) return '서비스를 잠시 쓸 수 없습니다. 잠시 뒤 다시 시도하면 됩니다.';
    try {
      final decoded = jsonDecode(body);
      if (decoded is Map && decoded['error'] is String) {
        return decoded['error'] as String;
      }
    } on FormatException {
      // 본문이 JSON 이 아니면 기본 문구를 쓴다.
    }
    return '랭킹을 불러오지 못했습니다 (상태 $status).';
  }
}
