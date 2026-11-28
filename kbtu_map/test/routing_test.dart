import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:kbtu_map/data/campus_repository.dart';
import 'package:kbtu_map/models/campus.dart';
import 'package:kbtu_map/routing/pathfinder.dart';
import 'package:kbtu_map/search/campus_search.dart';

void main() {
  late List<FloorMap> floors;
  late CampusGraph graph;

  setUpAll(() {
    final j = jsonDecode(File('assets/seed/campus.json').readAsStringSync()) as Map<String, dynamic>;
    floors = CampusRepository.floorsFromSeed(j);
    graph = CampusGraph(floors);
  });

  (int, MapShape) room(String number) {
    for (final f in floors) {
      for (final s in f.rooms) {
        if (s.number == number) return (f.level, s);
      }
    }
    throw StateError('нет комнаты $number');
  }

  test('в данных 6 этажей (0–5)', () {
    expect(floors.map((f) => f.level).toList(), [0, 1, 2, 3, 4, 5]);
  });

  test('JSON туда-обратно не теряет данные', () {
    for (final f in floors) {
      final back = FloorMap.fromJson(jsonDecode(jsonEncode(f.toJson())) as Map<String, dynamic>);
      expect(back.shapes.length, f.shapes.length);
      expect(back.nodes.length, f.nodes.length);
      expect(back.edges.length, f.edges.length);
    }
  });

  test('маршрут по одному этажу: 127 → 136', () {
    final (l1, a) = room('127');
    final (l2, b) = room('136');
    final r = graph.route(PlaceRef(l1, a.id), PlaceRef(l2, b.id))!;
    expect(r.segments.length, 1);
    expect(r.meters, greaterThan(5));
  });

  test('маршрут между этажами: 444 → 127 идёт по лестнице вниз', () {
    final (l1, a) = room('444');
    final (l2, b) = room('127');
    final r = graph.route(PlaceRef(l1, a.id), PlaceRef(l2, b.id))!;
    expect(r.segments.first.level, 4);
    expect(r.segments.last.level, 1);
    expect(r.segments.first.exitKind, NodeKind.stairs);
    final steps = r.instructions({for (final f in floors) f.level: f}, 'Аудитория 127');
    expect(steps.any((s) => s.contains('Спуститесь')), isTrue);
  });

  test('есть лифты, маршрут «На лифте» без лестниц', () {
    expect(graph.hasElevators, isTrue);
    final (l1, a) = room('444');
    final (l2, b) = room('127');
    final r = graph.route(PlaceRef(l1, a.id), PlaceRef(l2, b.id), mode: RouteMode.elevator)!;
    expect(r.usesElevator, isTrue);
    expect(r.segments.where((s) => s.exitKind == NodeKind.stairs), isEmpty);
    // а «По лестнице» лифт не использует, и шаги навигации есть для каждого этажа
    final st = graph.route(PlaceRef(l1, a.id), PlaceRef(l2, b.id), mode: RouteMode.stairs)!;
    expect(st.usesElevator, isFalse);
    final floorsMap = {for (final f in floors) f.level: f};
    expect(st.stepText(0, floorsMap, '127'), contains('лестниц'));
    expect(st.stepText(st.segments.length - 1, floorsMap, '127'), contains('127'));
  });

  test('от главного входа можно дойти до каждого помещения', () {
    final (lvl, entrance) = graph.entrances().firstWhere((e) => e.$2.name.contains('Главный'));
    final unreachable = <String>[];
    for (final f in floors) {
      for (final s in f.rooms) {
        final anchor = graph.anchorFor(f.level, s);
        final r = anchor == null ? null : graph.routeNodes(lvl, entrance.id, f.level, anchor.id);
        if (r == null) unreachable.add('${f.level}:${s.title}');
      }
    }
    expect(unreachable, isEmpty, reason: unreachable.join(', '));
  });

  test('поиск: номер, латиница/кириллица, опечатка, категория', () {
    final search = CampusSearch(floors, [
      Staff(id: 'x', fullName: 'Иванов Иван', position: 'Профессор', roomId: room('305').$2.id),
    ]);
    expect(search.search('127').first.shape.number, '127');
    expect(search.search('24a').first.shape.number, '24a');
    expect(search.search('216б').first.shape.number, '216b');
    expect(search.search('иванв').first.staff?.fullName, 'Иванов Иван');
    expect(search.search('туалет'), isNotEmpty);
  });
}
