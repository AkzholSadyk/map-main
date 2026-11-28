import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../models/campus.dart';
import '../../search/campus_search.dart';
import '../../state/campus_controller.dart';
import 'map_view.dart';

/// Поиск места. Возвращает [RoutePoint] через Navigator.pop.
class SearchScreen extends StatefulWidget {
  const SearchScreen({super.key, this.title = 'Аудитория, место или преподаватель', this.pickStart = false});

  final String title;

  /// true — выбираем «где я сейчас»: показываем ещё и входы в здание.
  final bool pickStart;

  @override
  State<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends State<SearchScreen> {
  final _q = TextEditingController();
  PlaceCategory? _category;

  static const _quick = [
    PlaceCategory.wc,
    PlaceCategory.food,
    PlaceCategory.coffee,
    PlaceCategory.dean,
    PlaceCategory.medical,
    PlaceCategory.library,
    PlaceCategory.coworking,
    PlaceCategory.water,
    PlaceCategory.lecture,
  ];

  @override
  void dispose() {
    _q.dispose();
    super.dispose();
  }

  void _pick(CampusController c, SearchHit h) => Navigator.pop(context, c.pointForShape(h.level, h.shape));

  @override
  Widget build(BuildContext context) {
    final c = context.watch<CampusController>();
    final cs = Theme.of(context).colorScheme;
    final query = _q.text.trim();
    final List<SearchHit> hits;
    if (query.isNotEmpty) {
      hits = c.search.search(query);
    } else if (_category != null) {
      hits = c.search.byCategory(_category!);
    } else {
      hits = const [];
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 0,
        title: TextField(
          controller: _q,
          autofocus: true,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: widget.pickStart ? 'Номер ближайшей двери' : widget.title,
            border: InputBorder.none,
            filled: false,
          ),
          onChanged: (_) => setState(() => _category = null),
        ),
        actions: [
          if (_q.text.isNotEmpty)
            IconButton(icon: const Icon(Icons.close), onPressed: () => setState(_q.clear)),
        ],
      ),
      body: ListView(
        children: [
          if (query.isEmpty) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
              child: Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final cat in _quick)
                    FilterChip(
                      avatar: Icon(CategoryStyle.icon(cat), size: 18),
                      label: Text(cat.label),
                      selected: _category == cat,
                      onSelected: (v) => setState(() => _category = v ? cat : null),
                    ),
                ],
              ),
            ),
            if (widget.pickStart && _category == null) ...[
              const _Header('Я у входа'),
              for (final (level, n) in c.graph.entrances())
                ListTile(
                  leading: const CircleAvatar(child: Icon(Icons.door_front_door)),
                  title: Text(n.name.isEmpty ? 'Вход' : n.name),
                  subtitle: Text('$level этаж'),
                  onTap: () => Navigator.pop(
                    context,
                    RoutePoint(level: level, nodeId: n.id, title: n.name.isEmpty ? 'Вход' : n.name, short: 'Вход'),
                  ),
                ),
            ],
          ],
          if (query.isNotEmpty && hits.isEmpty)
            Padding(
              padding: const EdgeInsets.all(32),
              child: Text('Ничего не нашлось', textAlign: TextAlign.center, style: TextStyle(color: cs.outline)),
            ),
          for (final h in hits)
            ListTile(
              leading: CircleAvatar(
                backgroundColor: CategoryStyle.tint(h.shape.category).withValues(alpha: 0.2),
                child: Icon(h.staff != null ? Icons.person : CategoryStyle.icon(h.shape.category),
                    color: CategoryStyle.tint(h.shape.category)),
              ),
              title: Text(h.title),
              subtitle: Text(h.subtitle, maxLines: 2, overflow: TextOverflow.ellipsis),
              trailing: _FloorBadge(h.level),
              onTap: () => _pick(c, h),
            ),
        ],
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header(this.text);
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
        child: Text(text, style: Theme.of(context).textTheme.titleSmall),
      );
}

class _FloorBadge extends StatelessWidget {
  const _FloorBadge(this.level);
  final int level;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(color: cs.secondaryContainer, borderRadius: BorderRadius.circular(20)),
      child: Text('$level эт.', style: TextStyle(color: cs.onSecondaryContainer, fontWeight: FontWeight.w600)),
    );
  }
}
