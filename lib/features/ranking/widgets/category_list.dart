import 'package:flutter/material.dart';

import '../../../ui/glass.dart';
import '../../skill_analysis/skill_categories.dart';

const _ink = Color(0xFF101828);
const _sub = Color(0xFF3A4658);
const _blue = Color(0xFF0064D1);

/// 랭킹 왼쪽의 분야 목록. 고르면 그 분야로 Hub에서 다시 불러온다.
///
/// [selected] 는 고른 분야의 slug. null 이면 "모든 분야" 가 선택된 것이다.
/// Hub가 분야별 전체 개수를 주지 않아 개수는 보이지 않는다.
class CategoryList extends StatelessWidget {
  const CategoryList({
    super.key,
    required this.selected,
    required this.onSelect,
  });

  final String? selected;
  final ValueChanged<String?> onSelect;

  @override
  Widget build(BuildContext context) => GlassPanel(
    radius: 24,
    child: ListView(
      padding: const EdgeInsets.all(8),
      children: [
        const Padding(
          padding: EdgeInsets.fromLTRB(12, 4, 12, 8),
          child: Text(
            '분야',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _sub,
            ),
          ),
        ),
        _row(
          key: const Key('ranking-category-all'),
          label: '모든 분야',
          isSelected: selected == null,
          onTap: () => onSelect(null),
        ),
        const Divider(height: 12, indent: 12, endIndent: 12),
        for (final category in skillCategories)
          _row(
            key: Key('ranking-category-${category.slug}'),
            label: category.label,
            isSelected: selected == category.slug,
            onTap: () => onSelect(category.slug),
          ),
      ],
    ),
  );

  Widget _row({
    required Key key,
    required String label,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    return Semantics(
      key: key,
      selected: isSelected,
      button: true,
      child: Material(
        color: isSelected ? const Color(0xE6FFFFFF) : Colors.transparent,
        borderRadius: BorderRadius.circular(14),
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 36),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: isSelected ? FontWeight.w600 : FontWeight.w400,
                  color: isSelected ? _blue : _ink,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
