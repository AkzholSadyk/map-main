import 'dart:async';
import 'dart:ui' show Offset;

import 'package:flutter/foundation.dart';

import '../data/campus_repository.dart';
import '../models/campus.dart';
import '../routing/pathfinder.dart';
import '../search/campus_search.dart';

/// Начало или конец маршрута: помещение или точка графа (например, вход).
class RoutePoint {
  const RoutePoint({required this.level, this.shapeId, this.nodeId, required this.title, required this.short});
  final int level;
  final String? shapeId;
  final String? nodeId;
  final String title;
  final String short;
}

/// Общее состояние карты: этажи, сотрудники, граф и поиск.
class CampusController extends ChangeNotifier {
  CampusController(this.repo) {
    _subscribe();
  }

  int _retries = 0;
  Timer? _retryTimer;

  /// Подписка на данные. Ошибка в Firestore закрывает подписку, поэтому переподписываемся
  /// (например, если токен с подтверждённой почтой пришёл чуть позже).
  void _subscribe() {
    _floorSub?.cancel();
    _staffSub?.cancel();
    _floorSub = repo.watchFloors().listen((f) {
      _floors = f;
      _graph = null;
      loading = false;
      error = null;
      _retries = 0;
      notifyListeners();
    }, onError: (Object e) {
      error = _describe(e);
      loading = false;
      notifyListeners();
      if (_retries < 5) {
        _retries++;
        _retryTimer?.cancel();
        _retryTimer = Timer(Duration(seconds: 2 * _retries), _subscribe);
      }
    });
    _staffSub = repo.watchStaff().listen((s) {
      _staff = s;
      notifyListeners();
    }, onError: (_) {});
  }

  /// Повторить загрузку вручную (кнопка на экране ошибки).
  void retry() {
    _retries = 0;
    loading = true;
    error = null;
    notifyListeners();
    _subscribe();
  }

  static String _describe(Object e) {
    final s = '$e';
    if (s.contains('permission-denied')) {
      return 'Нет доступа к карте. Проверьте, что почта @kbtu.kz подтверждена, '
          'или выйдите и войдите снова.';
    }
    if (s.contains('unavailable')) return 'Нет соединения с сервером. Проверьте интернет.';
    return s;
  }

  final CampusRepository repo;
  StreamSubscription<List<FloorMap>>? _floorSub;
  StreamSubscription<List<Staff>>? _staffSub;

  List<FloorMap> _floors = [];
  List<Staff> _staff = [];
  CampusGraph? _graph;
  bool loading = true;
  String? error;

  List<FloorMap> get floors => _floors;
  List<Staff> get staff => _staff;
  Map<int, FloorMap> get floorMap => {for (final f in _floors) f.level: f};

  FloorMap? floor(int level) {
    for (final f in _floors) {
      if (f.level == level) return f;
    }
    return null;
  }

  MapShape? shape(PlaceRef ref) => floor(ref.level)?.shape(ref.shapeId);

  CampusGraph get graph => _graph ??= CampusGraph(_floors);

  CampusSearch get search => CampusSearch(_floors, _staff);

  List<Staff> staffIn(String shapeId) => [for (final s in _staff) if (s.roomId == shapeId) s];

  /// Точка графа и точка на карте для начала/конца маршрута.
  (String, Offset)? _resolve(RoutePoint p) {
    final f = floor(p.level);
    if (f == null) return null;
    if (p.nodeId != null) {
      final n = f.node(p.nodeId);
      return n == null ? null : (n.id, n.pos);
    }
    final s = f.shape(p.shapeId);
    if (s == null) return null;
    final n = graph.anchorFor(p.level, s);
    return n == null ? null : (n.id, s.center);
  }

  /// Маршруты во всех режимах (без дублей: если лифт не нужен, вернётся один вариант).
  List<RouteResult> routes(RoutePoint from, RoutePoint to) {
    final a = _resolve(from), b = _resolve(to);
    if (a == null || b == null) return [];
    RouteResult? run(RouteMode m) =>
        graph.routeNodes(from.level, a.$1, to.level, b.$1, mode: m, startPoint: a.$2, endPoint: b.$2);
    // [0] — по лестнице, [1] — на лифте (null, если лифтом не добраться).
    final out = <RouteResult>[];
    final stairs = run(RouteMode.stairs);
    final lift = from.level != to.level ? run(RouteMode.elevator) : null;
    if (stairs != null) out.add(stairs);
    if (lift != null && lift.usesElevator) out.add(lift);
    // если лестницей не дойти, а лифтом можно — лифт будет единственным вариантом
    return out;
  }

  RoutePoint pointForShape(int level, MapShape s) =>
      RoutePoint(level: level, shapeId: s.id, title: s.title, short: s.label.isEmpty ? s.title : s.label);

  @override
  void dispose() {
    _retryTimer?.cancel();
    _floorSub?.cancel();
    _staffSub?.cancel();
    super.dispose();
  }
}
