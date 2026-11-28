import 'dart:math' as math;
import 'dart:ui';

/// Категории мест — по ним работает поиск, цвет и иконка на карте.
enum PlaceCategory {
  classroom('Аудитория'),
  lecture('Лекционный зал'),
  lab('Компьютерный класс / лаборатория'),
  office('Кабинет преподавателя'),
  dean('Деканат'),
  wc('Туалет'),
  wcMale('Мужской туалет'),
  wcFemale('Женский туалет'),
  food('Столовая'),
  coffee('Кофе / кафе'),
  water('Вода / кулер'),
  library('Библиотека'),
  coworking('Коворкинг'),
  medical('Медпункт'),
  hall('Зал / холл'),
  service('Служебное'),
  other('Другое');

  const PlaceCategory(this.label);
  final String label;

  static PlaceCategory parse(String? v) =>
      PlaceCategory.values.firstWhere((e) => e.name == v, orElse: () => PlaceCategory.other);

  bool get isWc => this == wc || this == wcMale || this == wcFemale;

  /// Подходит ли место под быстрый фильтр (например, «Туалет» находит и мужские, и женские).
  bool matches(PlaceCategory filter) => filter == wc ? isWc : this == filter;
}

/// Тип фигуры на плане.
/// building — контур/площадь здания (стены), room — помещение, которое можно искать.
enum ShapeKind {
  building,
  room;

  static ShapeKind parse(String? v) =>
      ShapeKind.values.firstWhere((e) => e.name == v, orElse: () => ShapeKind.room);
}

/// Тип точки навигационного графа.
enum NodeKind {
  corridor('Коридор'),
  stairs('Лестница'),
  elevator('Лифт'),
  entrance('Вход / выход');

  const NodeKind(this.label);
  final String label;

  static NodeKind parse(String? v) =>
      NodeKind.values.firstWhere((e) => e.name == v, orElse: () => NodeKind.corridor);

  bool get isVertical => this == stairs || this == elevator;
}

List<double> _flat(List<Offset> pts) => [for (final p in pts) ...[p.dx, p.dy]];

List<Offset> _unflat(List<dynamic>? raw) {
  if (raw == null) return [];
  final out = <Offset>[];
  for (var i = 0; i + 1 < raw.length; i += 2) {
    out.add(Offset((raw[i] as num).toDouble(), (raw[i + 1] as num).toDouble()));
  }
  return out;
}

/// Фигура на плане этажа (многоугольник; прямоугольник — это 4 точки).
class MapShape {
  MapShape({
    required this.id,
    required this.kind,
    required this.points,
    this.number = '',
    this.name = '',
    this.category = PlaceCategory.classroom,
    this.doorNodeId,
    this.description = '',
  });

  final String id;
  ShapeKind kind;
  List<Offset> points;
  String number;
  String name;
  PlaceCategory category;
  String? doorNodeId;
  String description;

  bool get isRoom => kind == ShapeKind.room;

  /// Как показывать место пользователю: «Аудитория 127», «Столовая», «Деканат ФИТ (301)».
  String get title {
    if (name.isNotEmpty && number.isNotEmpty) return '$name · $number';
    if (name.isNotEmpty) return name;
    if (number.isNotEmpty) {
      return category == PlaceCategory.classroom ? 'Аудитория $number' : '${category.label} $number';
    }
    return category.label;
  }

  /// Короткая подпись на самой карте.
  String get label => number.isNotEmpty ? number : name;

  Rect get bounds {
    if (points.isEmpty) return Rect.zero;
    var l = points.first.dx, t = points.first.dy, r = l, b = t;
    for (final p in points) {
      l = math.min(l, p.dx);
      t = math.min(t, p.dy);
      r = math.max(r, p.dx);
      b = math.max(b, p.dy);
    }
    return Rect.fromLTRB(l, t, r, b);
  }

  Offset get center {
    if (points.isEmpty) return Offset.zero;
    // Центр масс многоугольника, при вырожденной площади — центр рамки.
    double a = 0, cx = 0, cy = 0;
    for (var i = 0; i < points.length; i++) {
      final p = points[i], q = points[(i + 1) % points.length];
      final c = p.dx * q.dy - q.dx * p.dy;
      a += c;
      cx += (p.dx + q.dx) * c;
      cy += (p.dy + q.dy) * c;
    }
    if (a.abs() < 1e-6) return bounds.center;
    return Offset(cx / (3 * a), cy / (3 * a));
  }

  bool contains(Offset p) {
    var inside = false;
    for (var i = 0, j = points.length - 1; i < points.length; j = i++) {
      final a = points[i], b = points[j];
      if (((a.dy > p.dy) != (b.dy > p.dy)) &&
          (p.dx < (b.dx - a.dx) * (p.dy - a.dy) / (b.dy - a.dy) + a.dx)) {
        inside = !inside;
      }
    }
    return inside;
  }

  Path toPath() {
    final path = Path();
    if (points.isEmpty) return path;
    path.moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  MapShape copy() => MapShape(
        id: id,
        kind: kind,
        points: List.of(points),
        number: number,
        name: name,
        category: category,
        doorNodeId: doorNodeId,
        description: description,
      );

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.name,
        'points': _flat(points),
        'number': number,
        'name': name,
        'category': category.name,
        'doorNodeId': doorNodeId,
        'description': description,
      };

  factory MapShape.fromJson(Map<String, dynamic> j) => MapShape(
        id: j['id'] as String,
        kind: ShapeKind.parse(j['kind'] as String?),
        points: _unflat(j['points'] as List?),
        number: (j['number'] ?? '') as String,
        name: (j['name'] ?? '') as String,
        category: PlaceCategory.parse(j['category'] as String?),
        doorNodeId: j['doorNodeId'] as String?,
        description: (j['description'] ?? '') as String,
      );
}

/// Точка навигационного графа (коридор, лестница, лифт, вход).
/// Лестницы/лифты с одинаковым [verticalId] на соседних этажах связываются автоматически.
class NavNode {
  NavNode({required this.id, required this.pos, this.kind = NodeKind.corridor, this.verticalId, this.name = ''});

  final String id;
  Offset pos;
  NodeKind kind;
  String? verticalId;
  String name;

  NavNode copy() => NavNode(id: id, pos: pos, kind: kind, verticalId: verticalId, name: name);

  Map<String, dynamic> toJson() => {
        'id': id,
        'x': pos.dx,
        'y': pos.dy,
        'kind': kind.name,
        'verticalId': verticalId,
        'name': name,
      };

  factory NavNode.fromJson(Map<String, dynamic> j) => NavNode(
        id: j['id'] as String,
        pos: Offset((j['x'] as num).toDouble(), (j['y'] as num).toDouble()),
        kind: NodeKind.parse(j['kind'] as String?),
        verticalId: j['verticalId'] as String?,
        name: (j['name'] ?? '') as String,
      );
}

/// Проход между двумя точками на одном этаже.
class NavEdge {
  NavEdge(this.a, this.b);
  final String a;
  final String b;

  bool touches(String id) => a == id || b == id;
  bool same(String x, String y) => (a == x && b == y) || (a == y && b == x);

  Map<String, dynamic> toJson() => {'a': a, 'b': b};
  factory NavEdge.fromJson(Map<String, dynamic> j) => NavEdge(j['a'] as String, j['b'] as String);
}

/// Один этаж: геометрия + граф. Хранится одним документом (floors/L{level}).
class FloorMap {
  FloorMap({
    required this.level,
    required this.title,
    this.width = 1000,
    this.height = 850,
    this.metersPerUnit = 0.15,
    List<MapShape>? shapes,
    List<NavNode>? nodes,
    List<NavEdge>? edges,
  })  : shapes = shapes ?? [],
        nodes = nodes ?? [],
        edges = edges ?? [];

  final int level;
  String title;
  double width;
  double height;

  /// Сколько метров в одной единице холста — нужно для расчёта времени пути.
  double metersPerUnit;
  List<MapShape> shapes;
  List<NavNode> nodes;
  List<NavEdge> edges;

  String get docId => 'L$level';

  Iterable<MapShape> get rooms => shapes.where((s) => s.isRoom);

  NavNode? node(String? id) {
    if (id == null) return null;
    for (final n in nodes) {
      if (n.id == id) return n;
    }
    return null;
  }

  MapShape? shape(String? id) {
    if (id == null) return null;
    for (final s in shapes) {
      if (s.id == id) return s;
    }
    return null;
  }

  /// Ближайшая точка графа — если у комнаты не указана дверь.
  NavNode? nearestNode(Offset p, {bool Function(NavNode)? where}) {
    NavNode? best;
    var bestD = double.infinity;
    for (final n in nodes) {
      if (where != null && !where(n)) continue;
      final d = (n.pos - p).distanceSquared;
      if (d < bestD) {
        bestD = d;
        best = n;
      }
    }
    return best;
  }

  /// Самое «верхнее» помещение в точке (комнаты поверх контура здания).
  MapShape? hitShape(Offset p, {bool roomsOnly = true}) {
    for (final s in shapes.reversed) {
      if (roomsOnly && !s.isRoom) continue;
      if (s.contains(p)) return s;
    }
    return null;
  }

  FloorMap copy() => FloorMap(
        level: level,
        title: title,
        width: width,
        height: height,
        metersPerUnit: metersPerUnit,
        shapes: shapes.map((s) => s.copy()).toList(),
        nodes: nodes.map((n) => n.copy()).toList(),
        edges: edges.map((e) => NavEdge(e.a, e.b)).toList(),
      );

  Map<String, dynamic> toJson() => {
        'level': level,
        'title': title,
        'width': width,
        'height': height,
        'metersPerUnit': metersPerUnit,
        'shapes': shapes.map((s) => s.toJson()).toList(),
        'nodes': nodes.map((n) => n.toJson()).toList(),
        'edges': edges.map((e) => e.toJson()).toList(),
      };

  factory FloorMap.fromJson(Map<String, dynamic> j) => FloorMap(
        level: (j['level'] as num).toInt(),
        title: (j['title'] ?? '') as String,
        width: ((j['width'] ?? 1000) as num).toDouble(),
        height: ((j['height'] ?? 850) as num).toDouble(),
        metersPerUnit: ((j['metersPerUnit'] ?? 0.15) as num).toDouble(),
        shapes: [for (final s in (j['shapes'] as List? ?? [])) MapShape.fromJson(Map<String, dynamic>.from(s as Map))],
        nodes: [for (final n in (j['nodes'] as List? ?? [])) NavNode.fromJson(Map<String, dynamic>.from(n as Map))],
        edges: [for (final e in (j['edges'] as List? ?? [])) NavEdge.fromJson(Map<String, dynamic>.from(e as Map))],
      );
}

/// Преподаватель / сотрудник и его кабинет.
class Staff {
  Staff({
    required this.id,
    required this.fullName,
    this.position = '',
    this.department = '',
    this.level,
    this.roomId,
    this.email = '',
  });

  final String id;
  String fullName;
  String position;
  String department;
  int? level;
  String? roomId;
  String email;

  Map<String, dynamic> toJson() => {
        'id': id,
        'fullName': fullName,
        'position': position,
        'department': department,
        'level': level,
        'roomId': roomId,
        'email': email,
      };

  factory Staff.fromJson(Map<String, dynamic> j) => Staff(
        id: j['id'] as String,
        fullName: (j['fullName'] ?? '') as String,
        position: (j['position'] ?? '') as String,
        department: (j['department'] ?? '') as String,
        level: (j['level'] as num?)?.toInt(),
        roomId: j['roomId'] as String?,
        email: (j['email'] ?? '') as String,
      );
}

/// Ссылка на конкретное место: этаж + фигура.
class PlaceRef {
  const PlaceRef(this.level, this.shapeId);
  final int level;
  final String shapeId;

  @override
  bool operator ==(Object other) => other is PlaceRef && other.level == level && other.shapeId == shapeId;

  @override
  int get hashCode => Object.hash(level, shapeId);
}
