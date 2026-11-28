import 'dart:math' as math;

import '../models/campus.dart';

/// Результат поиска: место на карте (+ сотрудник, если искали по фамилии).
class SearchHit {
  SearchHit({required this.level, required this.shape, this.staff, required this.score});
  final int level;
  final MapShape shape;
  final Staff? staff;
  final double score;

  PlaceRef get ref => PlaceRef(level, shape.id);

  String get title => staff?.fullName ?? shape.title;

  String get subtitle {
    final floor = '$level этаж';
    if (staff != null) {
      final parts = [if (staff!.position.isNotEmpty) staff!.position, shape.title, floor];
      return parts.join(' · ');
    }
    final parts = [
      if (shape.name.isNotEmpty && shape.number.isEmpty) shape.category.label,
      if (shape.description.isNotEmpty) shape.description,
      floor,
    ];
    return parts.join(' · ');
  }
}

String normalize(String s) => s
    .toLowerCase()
    .replaceAll('ё', 'е')
    // латиница/кириллица в номерах: 24a == 24а, 216b == 216б
    .replaceAll('a', 'а')
    .replaceAll('b', 'б')
    .replaceAll('c', 'с')
    .replaceAll(RegExp(r'[\s\-–—.,№#]+'), ' ')
    .trim();

/// Расстояние Левенштейна — для опечаток в фамилиях.
int levenshtein(String a, String b) {
  if (a == b) return 0;
  if (a.isEmpty) return b.length;
  if (b.isEmpty) return a.length;
  var prev = List<int>.generate(b.length + 1, (i) => i);
  for (var i = 1; i <= a.length; i++) {
    final cur = List<int>.filled(b.length + 1, 0)..[0] = i;
    for (var j = 1; j <= b.length; j++) {
      final cost = a[i - 1] == b[j - 1] ? 0 : 1;
      cur[j] = math.min(math.min(cur[j - 1] + 1, prev[j] + 1), prev[j - 1] + cost);
    }
    prev = cur;
  }
  return prev[b.length];
}

/// Оценка совпадения строки [text] с запросом [q] (оба нормализованы). 0 — нет совпадения.
double _match(String text, String q) {
  if (text.isEmpty || q.isEmpty) return 0;
  if (text == q) return 100;
  if (text.startsWith(q)) return 80;
  final words = text.split(' ');
  if (words.any((w) => w.startsWith(q))) return 65;
  if (text.contains(q)) return 50;
  if (q.length >= 4) {
    // опечатка: сравниваем с каждым словом
    final allowed = q.length >= 7 ? 2 : 1;
    for (final w in words) {
      final cut = w.length > q.length ? w.substring(0, q.length) : w;
      if (levenshtein(cut, q) <= allowed) return 35;
    }
  }
  return 0;
}

class CampusSearch {
  CampusSearch(this.floors, this.staff);
  final List<FloorMap> floors;
  final List<Staff> staff;

  List<SearchHit> search(String query, {int limit = 40}) {
    final q = normalize(query);
    if (q.isEmpty) return [];
    final hits = <SearchHit>[];
    final shapeById = <String, (int, MapShape)>{};
    for (final f in floors) {
      for (final s in f.rooms) {
        shapeById[s.id] = (f.level, s);
        var score = math.max(
          _match(normalize(s.number), q) * 1.2,
          math.max(_match(normalize(s.name), q), _match(normalize(s.description), q) * 0.8),
        );
        score = math.max(score, _match(normalize(s.category.label), q) * 0.7);
        if (score > 0) hits.add(SearchHit(level: f.level, shape: s, score: score));
      }
    }
    for (final p in staff) {
      final loc = p.roomId == null ? null : shapeById[p.roomId];
      if (loc == null) continue;
      final score = math.max(_match(normalize(p.fullName), q) * 1.1,
          math.max(_match(normalize(p.department), q) * 0.6, _match(normalize(p.position), q) * 0.5));
      if (score > 0) hits.add(SearchHit(level: loc.$1, shape: loc.$2, staff: p, score: score));
    }
    hits.sort((a, b) {
      final c = b.score.compareTo(a.score);
      if (c != 0) return c;
      return a.shape.number.length.compareTo(b.shape.number.length);
    });
    return hits.take(limit).toList();
  }

  /// Все места указанной категории (быстрые кнопки «Туалет», «Столовая»…).
  List<SearchHit> byCategory(PlaceCategory c) => [
        for (final f in floors)
          for (final s in f.rooms)
            if (s.category.matches(c)) SearchHit(level: f.level, shape: s, score: 1),
      ];
}
