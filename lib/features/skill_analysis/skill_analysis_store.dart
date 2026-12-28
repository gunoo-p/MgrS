import 'package:flutter/foundation.dart';

import '../scan/skill.dart';
import 'skill_analysis.dart';
import 'skill_analysis_cache.dart';

/// 스킬 하나를 한국어로 분석한다. 로컬 LLM을 붙일 자리다.
typedef SkillAnalyze = Future<SkillAnalysis> Function(Skill skill);

/// 분석 결과가 없을 때 화면에 보이는 안내.
const analysisNotReady = '한국어 분석은 준비 중입니다.';

/// 분석 실패. [message]를 그대로 화면에 보인다.
class SkillAnalysisException implements Exception {
  const SkillAnalysisException(this.message);
  final String message;
  @override
  String toString() => 'SkillAnalysisException($message)';
}

/// 목록과 상세가 함께 쓰는 분석 결과 저장소.
/// 캐시에 있으면 캐시를, 없으면 [SkillAnalyze]로 분석한다. 한 번에 [concurrency]개씩 처리한다.
/// [SkillAnalyze]가 없으면 저장된 결과만 보인다.
class SkillAnalysisStore extends ChangeNotifier {
  SkillAnalysisStore({
    this.analyze,
    SkillAnalysisCache? cache,
    this.concurrency = 3,
  }) : _cache = cache ?? FileSkillAnalysisCache();

  final SkillAnalyze? analyze;
  final SkillAnalysisCache _cache;
  final int concurrency;

  /// 새로 분석할 수 있는지. false면 캐시만 읽는다.
  bool get canRequest => analyze != null;

  final Map<String, SkillAnalysis> _done = {};
  final Map<String, String> _errors = {};
  final Set<String> _pending = {};

  /// 분석기 없이 캐시를 읽었는데 결과가 없던 항목. 다시 읽지 않는다.
  final Set<String> _missing = {};
  final List<Skill> _queue = [];
  int _running = 0;
  bool _disposed = false;

  static bool canAnalyze(Skill s) =>
      s.problem == null && (s.skillMd?.trim().isNotEmpty ?? false);

  // 경로가 같아도 원문이 바뀌면 다른 항목으로 본다.
  static String _key(Skill s) => '${s.path}\n${s.skillMd.hashCode}';

  SkillAnalysis? analysisOf(Skill s) => _done[_key(s)];
  String? errorOf(Skill s) => _errors[_key(s)];
  bool isLoading(Skill s) => _pending.contains(_key(s));

  /// 아직 결과가 없는 스킬을 대기열에 넣는다. [first]면 맨 앞에 넣는다.
  void request(Iterable<Skill> skills, {bool first = false}) {
    final added = <Skill>[];
    for (final s in skills) {
      final key = _key(s);
      if (!canAnalyze(s) || _done.containsKey(key)) continue;
      if (_errors.containsKey(key) || _missing.contains(key)) continue;
      if (_pending.contains(key)) {
        if (first && _queue.any((q) => _key(q) == key)) {
          _queue.removeWhere((q) => _key(q) == key);
          added.add(s);
        }
        continue;
      }
      _pending.add(key);
      added.add(s);
    }
    if (added.isEmpty) return;
    first ? _queue.insertAll(0, added) : _queue.addAll(added);
    _notify();
    _pump();
  }

  /// 실패한 스킬을 다시 요청한다.
  void retry(Skill s) {
    _errors.remove(_key(s));
    request([s], first: true);
  }

  void _pump() {
    while (!_disposed && _running < concurrency && _queue.isNotEmpty) {
      _running++;
      _run(_queue.removeAt(0)).whenComplete(() {
        _running--;
        _pump();
      });
    }
  }

  Future<void> _run(Skill s) async {
    final key = _key(s);
    try {
      final cached = await _cache.load(s);
      final analyze = this.analyze;
      if (cached != null) {
        _done[key] = cached;
      } else if (analyze == null) {
        _missing.add(key);
      } else {
        final analysis = await analyze(s);
        await _cache.save(s, analysis);
        _done[key] = analysis;
      }
    } on SkillAnalysisException catch (e) {
      _errors[key] = e.message;
    } catch (_) {
      _errors[key] = '한국어 분석을 만들지 못했습니다.';
    }
    _pending.remove(key);
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _queue.clear();
    super.dispose();
  }
}
