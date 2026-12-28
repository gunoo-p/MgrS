import 'dart:async';

import 'package:flutter/material.dart';

import '../../ui/glass.dart';
import '../skill_analysis/ranking_analysis.dart';
import '../skill_analysis/skill_analysis_store.dart';
import '../skill_analysis/skill_categories.dart';
import '../skill_analysis/widgets/request_on_show.dart';
import 'data/ranking_api_client.dart';
import 'install/install_history.dart';
import 'install/skill_installer.dart';
import 'models/ranking_models.dart';
import 'ranking_detail_page.dart';
import 'widgets/category_list.dart';
import 'widgets/ranking_list_tile.dart';
import 'widgets/ranking_state_view.dart';

/// 입력을 멈추고 이만큼 지나면 검색한다.
const Duration _searchDelay = Duration(milliseconds: 400);

const _ink = Color(0xFF101828);
const _sub = Color(0xFF3A4658);
const _red = Color(0xFFB42318);
const _blue = Color(0xFF0064D1);

enum _Tab {
  stars(RankingView.stars, '스타'),
  newest(RankingView.newest, '최신');

  const _Tab(this.view, this.label);

  final RankingView view;
  final String label;
}

/// 탭마다 아래에 붙는 설명.
const _notes = {
  _Tab.stars: 'Claude Skills Hub 스타 수 순서입니다. 저장소마다 대표 스킬 하나를 보입니다.',
  _Tab.newest: 'Claude Skills Hub에 새로 올라온 순서입니다. 저장소마다 대표 스킬 하나를 보입니다.',
};

/// 보기 하나(탭 × 카테고리)의 불러오기 상태.
class _ViewState {
  final List<SkillRankItem> items = [];
  int nextOffset = 0;
  bool hasMore = false;
  bool loading = false;
  bool loaded = false;
  String? error;
}

/// 검색 상태. [query] 가 null 이면 검색 중이 아니다.
class _SearchState {
  String? query;
  List<SkillRankItem> items = const [];
  bool loading = false;
  String? error;

  /// 늦게 도착한 옛 응답을 버리기 위한 요청 번호.
  int serial = 0;
}

/// "랭킹" 탭. Claude Skills Hub 목록을 스타·최신 순으로 보이고 검색·카테고리로 거른다.
class RankingScreen extends StatefulWidget {
  const RankingScreen({
    super.key,
    this.client,
    this.installed = const {},
    this.installedClaude,
    this.installer,
    this.onInstalled,
    this.history,
    this.analysisStore,
    this.reset,
  });

  /// 없으면 기본 클라이언트를 만든다.
  final RankingApiClient? client;

  /// 알림이 오면 열린 상세를 닫고 첫 탭으로 돌아간다. 사이드바에서 랭킹 탭을 누를 때 쓴다.
  final Listenable? reset;

  /// 한국어 분석. null이면 기본 저장소를 만든다.
  final SkillAnalysisStore? analysisStore;

  /// 상세 화면에서 쓰는 설치기. 없으면 기본 설치기(홈 폴더)를 쓴다.
  final SkillInstaller? installer;

  /// 상세 화면에서 설치를 마친 뒤 부른다.
  final VoidCallback? onInstalled;

  /// 설치 기록. 앱 전체에서 하나를 같이 쓴다 (사이드바 "설치 중" 표시용).
  final InstallHistory? history;

  /// 내 스킬 이름들(모든 에이전트). 랭킹 항목과 이름이 같으면 "설치됨"으로 표시한다.
  final Set<String> installed;

  /// `~/.claude/skills`의 스킬 이름들. 상세의 Claude Code 설치 여부에 쓴다.
  /// null이면 [installed]를 쓴다.
  final Set<String>? installedClaude;

  @override
  State<RankingScreen> createState() => _RankingScreenState();
}

class _RankingScreenState extends State<RankingScreen> {
  late final RankingApiClient _client = widget.client ?? RankingApiClient();
  _Tab _tab = _Tab.stars;

  /// 고른 카테고리 slug. null 이면 모든 카테고리.
  String? _category;
  final Map<String, _ViewState> _states = {};

  final TextEditingController _searchText = TextEditingController();
  final _SearchState _search = _SearchState();
  Timer? _searchTimer;

  /// 열어 둔 상세. null 이면 목록을 보인다.
  SkillRankItem? _detail;

  SkillAnalysisStore? _ownStore;
  late final RankingAnalysis _analysis;

  String get _key => '${_tab.name}|${_category ?? ''}';
  _ViewState get _state => _states.putIfAbsent(_key, _ViewState.new);

  void _onAnalysis() {
    if (mounted) setState(() {});
  }

  void _onReset() {
    if (!mounted) return;
    setState(() => _detail = null);
    if (_tab != _Tab.stars) _select(_Tab.stars);
  }

  @override
  void didUpdateWidget(RankingScreen old) {
    super.didUpdateWidget(old);
    if (old.reset != widget.reset) {
      old.reset?.removeListener(_onReset);
      widget.reset?.addListener(_onReset);
    }
  }

  @override
  void initState() {
    super.initState();
    widget.reset?.addListener(_onReset);
    final store = widget.analysisStore ?? (_ownStore = SkillAnalysisStore());
    _analysis = RankingAnalysis(
      store: store,
      fetchDetail: (item) => _client.fetchDetail(item.id, folder: item.folder),
    )..addListener(_onAnalysis);
    _load(_state);
  }

  @override
  void dispose() {
    widget.reset?.removeListener(_onReset);
    _analysis
      ..removeListener(_onAnalysis)
      ..dispose();
    _ownStore?.dispose();
    _searchTimer?.cancel();
    _searchText.dispose();
    super.dispose();
  }

  bool get _searching => _search.query != null;

  // ---- 랭킹 보기 ----

  void _select(_Tab tab) {
    setState(() => _tab = tab);
    _openCurrent();
  }

  void _selectCategory(String? category) {
    setState(() => _category = category);
    if (_searching) {
      _runSearch(_search.query!);
    } else {
      _openCurrent();
    }
  }

  void _openCurrent() {
    final state = _state;
    if (!state.loaded && !state.loading) _load(state);
  }

  /// 지금 보기(검색 중이면 검색)를 처음부터 다시 불러온다.
  void _refresh() {
    if (_searching) {
      _runSearch(_search.query!);
      return;
    }
    if (_state.loading) return;
    _states.remove(_key);
    _load(_state);
  }

  /// 다음 분량을 불러와 이어 붙인다.
  Future<void> _load(_ViewState state) async {
    if (state.loading) return;
    final view = _tab.view;
    final category = _category;
    setState(() {
      state.loading = true;
      state.error = null;
    });
    try {
      final result = await _client.fetchPage(
        view,
        state.nextOffset,
        category: category,
      );
      if (!mounted) return;
      setState(() {
        // 페이지 사이에 순서가 바뀌면 같은 스킬이 다시 올 수 있다.
        final seen = {for (final i in state.items) i.id};
        state.items.addAll(result.items.where((i) => seen.add(i.id)));
        state.nextOffset = result.nextOffset;
        state.hasMore = result.hasMore;
        state.loaded = true;
        state.loading = false;
      });
    } on RankingApiException catch (e) {
      if (!mounted) return;
      setState(() {
        state.error = e.message;
        state.loading = false;
      });
    }
  }

  // ---- 검색 ----

  void _onSearchChanged(String text) {
    _searchTimer?.cancel();
    final query = text.trim();
    if (query.isEmpty) {
      _clearSearch(keepText: true);
      return;
    }
    if (query.length < 2) return;
    _searchTimer = Timer(_searchDelay, () => _runSearch(query));
  }

  void _onSearchSubmitted(String text) {
    _searchTimer?.cancel();
    final query = text.trim();
    if (query.length >= 2) _runSearch(query);
  }

  void _clearSearch({bool keepText = false}) {
    _searchTimer?.cancel();
    if (!keepText) _searchText.clear();
    setState(() {
      _search
        ..query = null
        ..items = const []
        ..loading = false
        ..error = null
        ..serial += 1;
    });
    _openCurrent();
  }

  Future<void> _runSearch(String query) async {
    final serial = ++_search.serial;
    setState(() {
      _search
        ..query = query
        ..loading = true
        ..error = null;
    });
    try {
      final result = await _client.search(query, category: _category);
      if (!mounted || serial != _search.serial) return;
      setState(() {
        _search
          ..items = result.items
          ..loading = false;
      });
    } on RankingApiException catch (e) {
      if (!mounted || serial != _search.serial) return;
      setState(() {
        _search
          ..items = const []
          ..error = e.message
          ..loading = false;
      });
    }
  }

  // ---- 화면 ----

  static Widget _chip(
    String label,
    bool selected,
    VoidCallback onTap, {
    Key? key,
  }) => Semantics(
    selected: selected,
    button: true,
    child: GlassTap(
      key: key,
      onTap: onTap,
      color: selected ? const Color(0xB3FFFFFF) : null,
      child: Text(
        label,
        style: TextStyle(
          fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
        ),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final detail = _detail;
    if (detail != null) {
      return RankingDetailPage(
        key: ValueKey(detail.id),
        item: detail,
        client: _client,
        installer: widget.installer,
        category: hubCategoryLabel(detail.category),
        stars: detail.stars,
        installed: (widget.installedClaude ?? widget.installed).contains(
          detail.name,
        ),
        onBack: () => setState(() => _detail = null),
        onInstalled: widget.onInstalled,
        history: widget.history,
        analysis: _analysis,
      );
    }
    final loading = _searching ? _search.loading : _state.loading;
    return DefaultTextStyle(
      style: const TextStyle(color: _ink, fontSize: 14, height: 1.5),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GlassPanel(
            radius: 30,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(
                children: [
                  const Expanded(
                    child: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        '랭킹',
                        style: TextStyle(
                          fontSize: 20,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  ...[
                    const SizedBox(width: 8),
                    GlassTap(
                      key: const Key('ranking-refresh'),
                      onTap: loading ? () {} : _refresh,
                      color: _blue,
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: loading
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Text(
                              '새로고침',
                              style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _searchField(),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: _searching
                ? Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(left: 8),
                          child: Text(
                            _search.loading
                                ? '"${_search.query}" 검색 중'
                                : '"${_search.query}" 검색 결과 ${_search.items.length}개',
                            key: const Key('ranking-search-summary'),
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                      ),
                      _chip(
                        '랭킹으로 돌아가기',
                        false,
                        _clearSearch,
                        key: const Key('ranking-search-back'),
                      ),
                    ],
                  )
                : Wrap(
                    spacing: 6,
                    children: [
                      for (final tab in _Tab.values)
                        _chip(
                          tab.label,
                          tab == _tab,
                          () => _select(tab),
                          key: Key('ranking-tab-${tab.name}'),
                        ),
                    ],
                  ),
          ),
          Padding(
            padding: const EdgeInsets.only(top: 8, left: 8),
            child: Text(
              [if (!_searching) _notes[_tab]!].join(' '),
              style: const TextStyle(fontSize: 12, color: _sub),
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(width: 200, child: _categoryList()),
                const SizedBox(width: 16),
                Expanded(child: _body()),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // TextField 는 Material 조상이 있어야 해서 배경을 Material 로 깐다.
  Widget _searchField() => Material(
    color: const Color(0xB3FFFFFF),
    borderRadius: BorderRadius.circular(22),
    child: SizedBox(
      height: 44,
      child: Row(
        children: [
          const Padding(
            padding: EdgeInsets.only(left: 14, right: 8),
            child: Icon(Icons.search, size: 20, color: _sub),
          ),
          Expanded(
            child: TextField(
              key: const Key('ranking-search-field'),
              controller: _searchText,
              onChanged: _onSearchChanged,
              onSubmitted: _onSearchSubmitted,
              textInputAction: TextInputAction.search,
              style: const TextStyle(fontSize: 14, color: _ink),
              decoration: const InputDecoration(
                isDense: true,
                border: InputBorder.none,
                hintText: 'Claude Skills Hub에서 스킬 검색 (2자 이상)',
                hintStyle: TextStyle(fontSize: 14, color: _sub),
              ),
            ),
          ),
          ValueListenableBuilder<TextEditingValue>(
            valueListenable: _searchText,
            builder: (context, value, _) => value.text.isEmpty
                ? const SizedBox(width: 14)
                : IconButton(
                    key: const Key('ranking-search-clear'),
                    tooltip: '검색어 지우기',
                    icon: const Icon(Icons.close, size: 18, color: _sub),
                    onPressed: _clearSearch,
                  ),
          ),
        ],
      ),
    ),
  );

  Widget _categoryList() =>
      CategoryList(selected: _category, onSelect: _selectCategory);

  Widget _body() {
    if (_searching) return _searchBody();
    final state = _state;
    if (!state.loaded) {
      if (state.error != null) {
        return RankingStateView.error(
          message: state.error!,
          onRetry: () => _load(state),
        );
      }
      return const RankingStateView.loading();
    }
    final rows = _rows(state.items);
    if (rows.isEmpty && !state.hasMore) {
      return const RankingStateView.empty();
    }
    return ListView(
      key: PageStorageKey<String>('ranking-list-$_key'),
      children: [...rows, _footer(state)],
    );
  }

  Widget _searchBody() {
    if (_search.loading && _search.items.isEmpty) {
      return const RankingStateView.loading();
    }
    if (_search.error != null) {
      return RankingStateView.error(
        message: _search.error!,
        onRetry: () => _runSearch(_search.query!),
      );
    }
    final rows = _rows(_search.items);
    if (rows.isEmpty) return const RankingStateView.empty();
    return ListView(
      key: const PageStorageKey<String>('ranking-list-search'),
      children: rows,
    );
  }

  List<Widget> _rows(List<SkillRankItem> items) => [
    for (final (i, item) in items.indexed)
      // 화면에 그려질 때 개요 분석을 요청한다.
      RequestOnShow(
        key: ValueKey('ranking-row-${item.id}'),
        onShow: () => _analysis.request(item),
        child: RankingListTile(
          rank: i + 1,
          name: item.name,
          source: item.source,
          installed: widget.installed.contains(item.name),
          stars: item.stars,
          category: hubCategoryLabel(item.category),
          summary: _summaryOf(item),
          onTap: () => setState(() => _detail = item),
        ),
      ),
  ];

  /// 한국어 짧은 개요. 없으면 Hub의 원문 설명.
  String _summaryOf(SkillRankItem item) {
    final a = _analysis.analysisOf(item);
    if (a == null) return item.description;
    return a.summary.isNotEmpty ? a.summary : a.overview;
  }

  Widget _footer(_ViewState state) {
    if (state.loading) {
      return const Padding(
        padding: EdgeInsets.all(16),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      child: Column(
        children: [
          if (state.error != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Text(
                state.error!,
                key: const Key('ranking-more-error'),
                textAlign: TextAlign.center,
                style: const TextStyle(color: _red),
              ),
            ),
          if (state.hasMore)
            GlassTap(
              key: const Key('ranking-next-page'),
              onTap: () => _load(state),
              color: const Color(0xB3FFFFFF),
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: const Text(
                '더 보기',
                style: TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
        ],
      ),
    );
  }
}
