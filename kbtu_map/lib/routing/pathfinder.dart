import 'dart:collection';
import 'dart:ui';

import '../models/campus.dart';

/// Режим маршрута.
enum RouteMode {
  stairs('По лестнице'),
  elevator('На лифте');

  const RouteMode(this.label);
  final String label;
}

/// Скорость пешехода и «цена» смены этажа — в метрах-эквивалентах.
class RouteCosts {
  static const walkSpeed = 1.3; // м/с
  static const stairsPerFloor = 35.0; // ~27 с на этаж (два пролёта + площадка)
  static const elevatorPerFloor = 8.0;
  static const elevatorWait = 40.0; // ~30 с ожидания лифта (добавляется один раз)
}

/// Кусок маршрута на одном этаже.
class RouteSegment {
  RouteSegment(this.level, this.points, {this.exitKind, this.nextLevel});
  final int level;
  final List<Offset> points;

  /// Как уходим с этажа (лестница/лифт) и на какой этаж — null для последнего куска.
  final NodeKind? exitKind;
  final int? nextLevel;

  double length(double metersPerUnit) {
    var d = 0.0;
    for (var i = 1; i < points.length; i++) {
      d += (points[i] - points[i - 1]).distance;
    }
    return d * metersPerUnit;
  }
}

class RouteResult {
  RouteResult({required this.segments, required this.meters, required this.mode, required this.usesElevator});
  final List<RouteSegment> segments;
  final double meters;
  final RouteMode mode;
  final bool usesElevator;

  int get seconds => (meters / RouteCosts.walkSpeed).round() + (usesElevator ? 30 : 0);
  int get minutes => (seconds / 60).ceil().clamp(1, 999);
  Set<int> get levels => {for (final s in segments) s.level};
  RouteSegment? segmentOn(int level) {
    for (final s in segments) {
      if (s.level == level) return s;
    }
    return null;
  }

  /// Текст шага навигации для куска маршрута [i] (один шаг = один этаж).
  String stepText(int i, Map<int, FloorMap> floors, String toTitle) {
    final s = segments[i];
    final m = s.length(floors[s.level]?.metersPerUnit ?? 0.15).round();
    if (s.exitKind != null && s.nextLevel != null) {
      final up = s.nextLevel! > s.level;
      final lift = s.exitKind == NodeKind.elevator;
      return 'Пройдите ~$m м до ${lift ? 'лифта' : 'лестницы'} и '
          '${up ? 'поднимитесь' : 'спуститесь'} ${lift ? 'на лифте' : 'по лестнице'} на ${s.nextLevel} этаж';
    }
    return i == 0 ? 'Пройдите ~$m м — $toTitle будет рядом' : 'Вы на ${s.level} этаже. Пройдите ~$m м до цели: $toTitle';
  }

  /// Пошаговые подсказки текстом.
  List<String> instructions(Map<int, FloorMap> floors, String toTitle) {
    final out = <String>[];
    for (final s in segments) {
      final m = s.length(floors[s.level]?.metersPerUnit ?? 0.15).round();
      final floorName = s.level == 0 ? '0 этаже' : '${s.level} этаже';
      if (s.exitKind != null && s.nextLevel != null) {
        final up = s.nextLevel! > s.level;
        final how = s.exitKind == NodeKind.elevator ? 'на лифте' : 'по лестнице';
        out.add('На $floorName пройдите ~$m м до ${s.exitKind == NodeKind.elevator ? 'лифта' : 'лестницы'}');
        out.add('${up ? 'Поднимитесь' : 'Спуститесь'} $how на ${s.nextLevel} этаж');
      } else {
        out.add('На $floorName пройдите ~$m м — $toTitle будет рядом');
      }
    }
    return out;
  }
}

class _Edge {
  _Edge(this.to, this.cost, {this.vertical});
  final String to;
  final double cost;
  final NodeKind? vertical;
}

class _NodeRef {
  _NodeRef(this.level, this.node);
  final int level;
  final NavNode node;
}

/// Навигационный граф всего здания + алгоритм Дейкстры.
class CampusGraph {
  CampusGraph(List<FloorMap> floors) {
    for (final f in floors) {
      _floors[f.level] = f;
      for (final n in f.nodes) {
        _nodes[_key(f.level, n.id)] = _NodeRef(f.level, n);
      }
      for (final e in f.edges) {
        final a = f.node(e.a), b = f.node(e.b);
        if (a == null || b == null) continue;
        final cost = (a.pos - b.pos).distance * f.metersPerUnit;
        _add(_key(f.level, a.id), _Edge(_key(f.level, b.id), cost));
        _add(_key(f.level, b.id), _Edge(_key(f.level, a.id), cost));
      }
    }
    // Вертикальные связи: одинаковый verticalId на соседних (по списку) этажах.
    final groups = <String, List<_NodeRef>>{};
    for (final r in _nodes.values) {
      final vid = r.node.verticalId;
      if (r.node.kind.isVertical && vid != null && vid.isNotEmpty) {
        groups.putIfAbsent('${r.node.kind.name}:$vid', () => []).add(r);
      }
    }
    for (final g in groups.values) {
      g.sort((a, b) => a.level.compareTo(b.level));
      for (var i = 1; i < g.length; i++) {
        final a = g[i - 1], b = g[i];
        if (a.level == b.level) continue;
        final floors = (b.level - a.level).abs();
        final kind = a.node.kind;
        final cost = floors * (kind == NodeKind.elevator ? RouteCosts.elevatorPerFloor : RouteCosts.stairsPerFloor);
        _add(_key(a.level, a.node.id), _Edge(_key(b.level, b.node.id), cost, vertical: kind));
        _add(_key(b.level, b.node.id), _Edge(_key(a.level, a.node.id), cost, vertical: kind));
      }
    }
  }

  final _floors = <int, FloorMap>{};
  final _nodes = <String, _NodeRef>{};
  final _adj = <String, List<_Edge>>{};

  static String _key(int level, String id) => '$level|$id';

  void _add(String from, _Edge e) => _adj.putIfAbsent(from, () => []).add(e);

  bool get hasElevators => _nodes.values.any((r) => r.node.kind == NodeKind.elevator);

  /// Точка графа, от которой/к которой идём для помещения.
  NavNode? anchorFor(int level, MapShape shape) {
    final f = _floors[level];
    if (f == null) return null;
    return f.node(shape.doorNodeId) ?? f.nearestNode(shape.center);
  }

  RouteResult? route(PlaceRef from, PlaceRef to, {RouteMode mode = RouteMode.stairs}) {
    final fs = _floors[from.level]?.shape(from.shapeId);
    final ts = _floors[to.level]?.shape(to.shapeId);
    if (fs == null || ts == null) return null;
    final a = anchorFor(from.level, fs), b = anchorFor(to.level, ts);
    if (a == null || b == null) return null;
    return routeNodes(from.level, a.id, to.level, b.id,
        mode: mode, startPoint: fs.center, endPoint: ts.center);
  }

  RouteResult? routeNodes(int fromLevel, String fromId, int toLevel, String toId,
      {RouteMode mode = RouteMode.stairs, Offset? startPoint, Offset? endPoint}) {
    final start = _key(fromLevel, fromId), goal = _key(toLevel, toId);
    if (!_nodes.containsKey(start) || !_nodes.containsKey(goal)) return null;

    final dist = <String, double>{start: 0};
    final prev = <String, String>{};
    final prevVertical = <String, NodeKind?>{};
    final pq = SplayTreeSet<(double, String)>((x, y) {
      final c = x.$1.compareTo(y.$1);
      return c != 0 ? c : x.$2.compareTo(y.$2);
    })
      ..add((0, start));

    while (pq.isNotEmpty) {
      final cur = pq.first;
      pq.remove(cur);
      final (d, u) = cur;
      if (u == goal) break;
      if (d > (dist[u] ?? double.infinity)) continue;
      for (final e in _adj[u] ?? const <_Edge>[]) {
        if (mode == RouteMode.elevator && e.vertical == NodeKind.stairs) continue;
        if (mode == RouteMode.stairs && e.vertical == NodeKind.elevator) continue;
        var cost = e.cost;
        // ожидание лифта — только при входе в лифт, а не на каждом этаже
        if (e.vertical == NodeKind.elevator && prevVertical[u] != NodeKind.elevator) {
          cost += RouteCosts.elevatorWait;
        }
        final nd = d + cost;
        if (nd < (dist[e.to] ?? double.infinity)) {
          final old = dist[e.to];
          if (old != null) pq.remove((old, e.to));
          dist[e.to] = nd;
          prev[e.to] = u;
          prevVertical[e.to] = e.vertical;
          pq.add((nd, e.to));
        }
      }
    }
    if (!dist.containsKey(goal)) return null;

    final path = <String>[goal];
    while (path.last != start) {
      path.add(prev[path.last]!);
    }
    final keys = path.reversed.toList();

    final segments = <RouteSegment>[];
    var pts = <Offset>[];
    var level = _nodes[keys.first]!.level;
    var usesElevator = false;
    if (startPoint != null) pts.add(startPoint);
    for (var i = 0; i < keys.length; i++) {
      final r = _nodes[keys[i]]!;
      if (r.level != level) {
        final prevNode = _nodes[keys[i - 1]]!.node;
        if (prevNode.kind == NodeKind.elevator) usesElevator = true;
        segments.add(RouteSegment(level, pts, exitKind: prevNode.kind, nextLevel: r.level));
        pts = [];
        level = r.level;
      }
      pts.add(r.node.pos);
    }
    if (endPoint != null) pts.add(endPoint);
    segments.add(RouteSegment(level, pts));
    // Промежуточные этажи, где просто проходим по шахте, не показываем — склеиваем.
    final merged = <RouteSegment>[];
    for (final s in segments) {
      final isPassThrough = s.points.length <= 1 && s.exitKind != null;
      if (isPassThrough && merged.isNotEmpty) {
        final last = merged.removeLast();
        merged.add(RouteSegment(last.level, last.points, exitKind: last.exitKind, nextLevel: s.nextLevel));
      } else {
        merged.add(s);
      }
    }
    return RouteResult(segments: merged, meters: dist[goal]!, mode: mode, usesElevator: usesElevator);
  }

  /// Ближайший вход в здание (для «Я у входа»).
  List<(int, NavNode)> entrances() => [
        for (final r in _nodes.values)
          if (r.node.kind == NodeKind.entrance) (r.level, r.node),
      ];
}
