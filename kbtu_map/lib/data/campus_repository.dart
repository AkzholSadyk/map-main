import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:path_provider/path_provider.dart';

import '../models/campus.dart';

/// Данные кампуса: этажи и сотрудники.
/// Две реализации: Firestore (общая база для всех) и локальная (демо без Firebase).
abstract class CampusRepository {
  Stream<List<FloorMap>> watchFloors();
  Stream<List<Staff>> watchStaff();
  Future<void> saveFloor(FloorMap floor);
  Future<void> saveStaff(Staff staff);
  Future<void> deleteStaff(String id);

  /// Перезаписать все этажи планами из assets/seed/campus.json.
  Future<void> importSeed();

  static Future<Map<String, dynamic>> loadSeedJson() async {
    final raw = await rootBundle.loadString('assets/seed/campus.json');
    return jsonDecode(raw) as Map<String, dynamic>;
  }

  static List<FloorMap> floorsFromSeed(Map<String, dynamic> j) => [
        for (final f in (j['floors'] as List)) FloorMap.fromJson(Map<String, dynamic>.from(f as Map)),
      ];
}

/// Firestore: floors/L{level}, staff/{id}.
class FirestoreCampusRepository implements CampusRepository {
  FirestoreCampusRepository(this._db);
  final FirebaseFirestore _db;

  CollectionReference<Map<String, dynamic>> get _floors => _db.collection('floors');
  CollectionReference<Map<String, dynamic>> get _staff => _db.collection('staff');

  List<FloorMap>? _seed;

  Future<List<FloorMap>> _seedFloors() async =>
      _seed ??= CampusRepository.floorsFromSeed(await CampusRepository.loadSeedJson());

  /// Этажи из облака. Если в облаке пусто — встроенные планы KBTU,
  /// чтобы студент никогда не видел пустой экран. Админ потом публикует свои правки.
  @override
  Stream<List<FloorMap>> watchFloors() async* {
    // Сразу показываем встроенные планы, пока не пришёл ответ из облака.
    yield await _seedFloors();
    await for (final s in _floors.snapshots()) {
      if (s.docs.isEmpty) {
        yield await _seedFloors();
        continue;
      }
      final list = s.docs.map((d) => FloorMap.fromJson(d.data())).toList();
      list.sort((a, b) => a.level.compareTo(b.level));
      yield list;
    }
  }

  @override
  Stream<List<Staff>> watchStaff() =>
      _staff.snapshots().map((s) => s.docs.map((d) => Staff.fromJson(d.data())).toList());

  @override
  Future<void> saveFloor(FloorMap floor) =>
      _floors.doc(floor.docId).set({...floor.toJson(), 'updatedAt': FieldValue.serverTimestamp()});

  @override
  Future<void> saveStaff(Staff staff) => _staff.doc(staff.id).set(staff.toJson());

  @override
  Future<void> deleteStaff(String id) => _staff.doc(id).delete();

  @override
  Future<void> importSeed() async {
    final floors = CampusRepository.floorsFromSeed(await CampusRepository.loadSeedJson());
    final batch = _db.batch();
    for (final f in floors) {
      batch.set(_floors.doc(f.docId), {...f.toJson(), 'updatedAt': FieldValue.serverTimestamp()});
    }
    await batch.commit();
  }
}

/// Локальный режим: данные лежат в файле на телефоне. Нужен, пока Firebase не подключён.
class LocalCampusRepository implements CampusRepository {
  final _floorsCtrl = StreamController<List<FloorMap>>.broadcast();
  final _staffCtrl = StreamController<List<Staff>>.broadcast();
  List<FloorMap> _floors = [];
  List<Staff> _staff = [];
  Future<void>? _loading;

  Future<File> get _file async => File('${(await getApplicationDocumentsDirectory()).path}/campus_local.json');

  Future<void> _ensureLoaded() => _loading ??= _load();

  /// Простая контрольная сумма встроенных планов: если планы в приложении обновились,
  /// демо-данные на устройстве перезагружаются.
  static Future<String> _seedStamp() async {
    final raw = await rootBundle.loadString('assets/seed/campus.json');
    var h = 0;
    for (final c in raw.codeUnits) {
      h = (h * 31 + c) & 0x7fffffff;
    }
    return '${raw.length}:$h';
  }

  Future<void> _load() async {
    try {
      final f = await _file;
      if (await f.exists()) {
        final j = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
        if (j['seedStamp'] != await _seedStamp()) throw StateError('seed changed');
        _floors = CampusRepository.floorsFromSeed(j);
        _staff = [for (final s in (j['staff'] as List? ?? [])) Staff.fromJson(Map<String, dynamic>.from(s as Map))];
        return;
      }
    } catch (_) {
      // повреждённый файл — просто загрузим планы заново
    }
    final seed = await CampusRepository.loadSeedJson();
    _floors = CampusRepository.floorsFromSeed(seed);
    _staff = [];
    await _persist();
  }

  Future<void> _persist() async {
    final f = await _file;
    await f.writeAsString(jsonEncode({
      'seedStamp': await _seedStamp(),
      'floors': _floors.map((e) => e.toJson()).toList(),
      'staff': _staff.map((e) => e.toJson()).toList(),
    }));
  }

  void _emit() {
    _floorsCtrl.add(List.of(_floors));
    _staffCtrl.add(List.of(_staff));
  }

  @override
  Stream<List<FloorMap>> watchFloors() async* {
    await _ensureLoaded();
    yield List.of(_floors);
    yield* _floorsCtrl.stream;
  }

  @override
  Stream<List<Staff>> watchStaff() async* {
    await _ensureLoaded();
    yield List.of(_staff);
    yield* _staffCtrl.stream;
  }

  @override
  Future<void> saveFloor(FloorMap floor) async {
    await _ensureLoaded();
    _floors = [for (final f in _floors) if (f.level != floor.level) f, floor.copy()]
      ..sort((a, b) => a.level.compareTo(b.level));
    await _persist();
    _emit();
  }

  @override
  Future<void> saveStaff(Staff staff) async {
    await _ensureLoaded();
    _staff = [for (final s in _staff) if (s.id != staff.id) s, staff];
    await _persist();
    _emit();
  }

  @override
  Future<void> deleteStaff(String id) async {
    await _ensureLoaded();
    _staff.removeWhere((s) => s.id == id);
    await _persist();
    _emit();
  }

  @override
  Future<void> importSeed() async {
    await _ensureLoaded();
    _floors = CampusRepository.floorsFromSeed(await CampusRepository.loadSeedJson());
    await _persist();
    _emit();
  }
}
