import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../models/campus.dart';
import '../../state/campus_controller.dart';
import '../map/map_view.dart';
import 'staff_screen.dart';

enum EditTool {
  select('Выбор', Icons.touch_app_outlined, 'Нажмите на комнату или точку, чтобы изменить'),
  room('Комната', Icons.crop_square, 'Проведите пальцем — нарисуется прямоугольная комната'),
  polygon('Сложная', Icons.pentagon_outlined, 'Ставьте углы комнаты по очереди, затем «Готово»'),
  building('Стены', Icons.domain, 'Проведите пальцем — добавится часть здания (контур стен)'),
  node('Коридор', Icons.timeline, 'Ставьте точки по коридору — они соединяются по цепочке'),
  edge('Связь', Icons.share_outlined, 'Нажмите две точки, чтобы соединить/разъединить их'),
  stairs('Лестница', Icons.stairs, 'Нажмите, где лестница. Одинаковый ID на этажах = одна лестница'),
  elevator('Лифт', Icons.elevator_outlined, 'Нажмите, где лифт. Одинаковый ID на этажах = одна шахта'),
  entrance('Вход', Icons.door_front_door_outlined, 'Нажмите, где вход в здание'),
  point('Точка', Icons.add_location_alt_outlined, 'Нажмите, где кулер, кофе, автомат или туалет'),
  move('Двигать', Icons.open_with, 'Перетащите точку или комнату'),
  delete('Удалить', Icons.delete_outline, 'Нажмите на точку или комнату, чтобы удалить'),
  door('Дверь', Icons.sensor_door_outlined, 'Нажмите точку коридора у двери этой комнаты');

  const EditTool(this.label, this.icon, this.hint);
  final String label;
  final IconData icon;
  final String hint;

  bool get draws => this == room || this == building || this == move;
}

/// Подложка-фото для обводки плана (хранится только на этом телефоне).
class _Backdrop {
  _Backdrop(this.file, this.size, {this.left = 0, this.top = 0, this.scale = 1, this.opacity = 0.5});
  final File file;
  final Size size;
  double left;
  double top;
  double scale;
  double opacity;
}

class FloorEditor extends StatefulWidget {
  const FloorEditor({super.key, required this.level});
  final int level;

  @override
  State<FloorEditor> createState() => _FloorEditorState();
}

class _FloorEditorState extends State<FloorEditor> {
  late FloorMap _f;
  final _undo = <String>[];
  final _view = MapViewController();
  bool _dirty = false;
  bool _saving = false;
  EditTool _tool = EditTool.select;
  bool _showGraph = true;
  String? _selNode;
  String? _doorFor; // id комнаты, для которой указываем дверь
  final List<Offset> _draft = [];

  // жесты
  Offset? _downLocal;
  Offset? _downGlobal;
  Offset? _dragLast;
  String? _dragNode;
  String? _dragShape;
  bool _dragPushed = false;

  _Backdrop? _bg;

  static const _uuid = Uuid();

  @override
  void initState() {
    super.initState();
    _f = context.read<CampusController>().floor(widget.level)!.copy();
    _loadBackdrop();
  }

  @override
  void dispose() {
    _view.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------- история
  void _push() {
    _undo.add(jsonEncode(_f.toJson()));
    if (_undo.length > 60) _undo.removeAt(0);
    _dirty = true;
  }

  void _changed() {
    FloorPainter.invalidate(_f);
    setState(() {});
  }

  void _doUndo() {
    if (_undo.isEmpty) return;
    _f = FloorMap.fromJson(jsonDecode(_undo.removeLast()) as Map<String, dynamic>);
    _selNode = null;
    _changed();
  }

  String _id(String p) => '${p}_${_uuid.v4().substring(0, 8)}';

  // ---------------------------------------------------------------- геометрия
  NavNode? _nodeAt(Offset p, [double r = 16]) {
    NavNode? best;
    var bd = r * r;
    for (final n in _f.nodes) {
      final d = (n.pos - p).distanceSquared;
      if (d <= bd) {
        bd = d;
        best = n;
      }
    }
    return best;
  }

  MapShape? _shapeAt(Offset p) => _f.hitShape(p) ?? _f.hitShape(p, roomsOnly: false);

  /// Выравнивание по уже стоящим точкам — чтобы коридоры были ровными.
  Offset _snap(Offset p) {
    var x = (p.dx / 2).roundToDouble() * 2, y = (p.dy / 2).roundToDouble() * 2;
    for (final n in _f.nodes) {
      if ((n.pos.dx - x).abs() < 7) x = n.pos.dx;
      if ((n.pos.dy - y).abs() < 7) y = n.pos.dy;
    }
    return Offset(x, y);
  }

  List<Offset> _rect(Offset a, Offset b) {
    final r = Rect.fromPoints(_snap(a), _snap(b));
    return [r.topLeft, r.topRight, r.bottomRight, r.bottomLeft];
  }

  void _connect(String a, String b) {
    if (a == b) return;
    if (_f.edges.any((e) => e.same(a, b))) return;
    _f.edges.add(NavEdge(a, b));
  }

  NavNode? _nearestCorridor(Offset p, String exceptId) => _f.nearestNode(p, where: (n) => n.id != exceptId);

  // ---------------------------------------------------------------- жесты
  void _onDown(PointerEvent e) {
    _downLocal = e.localPosition;
    _downGlobal = e.position;
    _dragLast = e.localPosition;
    _dragNode = null;
    _dragShape = null;
    _dragPushed = false;
    if (_tool == EditTool.move) {
      final n = _nodeAt(e.localPosition);
      if (n != null) {
        _dragNode = n.id;
      } else {
        _dragShape = _shapeAt(e.localPosition)?.id;
      }
    }
  }

  void _onMove(PointerEvent e) {
    final p = e.localPosition;
    if (_tool == EditTool.room || _tool == EditTool.building) {
      if (_downLocal != null) {
        _draft
          ..clear()
          ..addAll(_rect(_downLocal!, p));
        setState(() {});
      }
    } else if (_tool == EditTool.move && (_dragNode != null || _dragShape != null)) {
      if (!_dragPushed) {
        _push();
        _dragPushed = true;
      }
      final d = p - (_dragLast ?? p);
      if (_dragNode != null) {
        _f.node(_dragNode)!.pos = _snap(p);
      } else {
        final s = _f.shape(_dragShape)!;
        s.points = [for (final q in s.points) q + d];
      }
      _dragLast = p;
      _changed();
    }
  }

  void _onUp(PointerEvent e) {
    final moved = _downGlobal == null ? 0.0 : (e.position - _downGlobal!).distance;
    final p = e.localPosition;
    if ((_tool == EditTool.room || _tool == EditTool.building) && _downLocal != null) {
      final pts = _rect(_downLocal!, p);
      _draft.clear();
      final r = Rect.fromPoints(pts[0], pts[2]);
      if (r.width >= 6 && r.height >= 6) {
        _push();
        final s = MapShape(
          id: _id('s'),
          kind: _tool == EditTool.room ? ShapeKind.room : ShapeKind.building,
          points: pts,
        );
        if (s.isRoom) {
          s.doorNodeId = _f.nearestNode(s.center)?.id;
          _f.shapes.add(s);
        } else {
          // стены рисуем под комнатами
          final firstRoom = _f.shapes.indexWhere((x) => x.isRoom);
          _f.shapes.insert(firstRoom < 0 ? _f.shapes.length : firstRoom, s);
        }
        _changed();
        if (s.isRoom) _editRoom(s);
      } else {
        setState(() {});
      }
    } else if (moved < 10 && !_tool.draws) {
      _tap(p);
    } else if (_tool == EditTool.move) {
      _dragNode = null;
      _dragShape = null;
    }
    _downLocal = null;
  }

  Future<void> _tap(Offset p) async {
    switch (_tool) {
      case EditTool.select:
        final n = _nodeAt(p);
        if (n != null && _showGraph) {
          setState(() => _selNode = n.id);
          await _editNode(n);
          return;
        }
        final s = _shapeAt(p);
        if (s == null) {
          setState(() => _selNode = null);
        } else if (s.isRoom) {
          await _editRoom(s);
        } else {
          await _editBuilding(s);
        }
      case EditTool.polygon:
        setState(() => _draft.add(_snap(p)));
      case EditTool.node:
        final existing = _nodeAt(p);
        if (existing != null) {
          setState(() => _selNode = existing.id);
          return;
        }
        _push();
        final n = NavNode(id: _id('n'), pos: _snap(p));
        _f.nodes.add(n);
        if (_selNode != null && _f.node(_selNode) != null) _connect(_selNode!, n.id);
        _selNode = n.id;
        _changed();
      case EditTool.edge:
        final n = _nodeAt(p);
        if (n == null) {
          setState(() => _selNode = null);
          return;
        }
        if (_selNode == null || _selNode == n.id) {
          setState(() => _selNode = n.id);
          return;
        }
        _push();
        final exist = _f.edges.where((e) => e.same(_selNode!, n.id)).toList();
        if (exist.isNotEmpty) {
          _f.edges.removeWhere((e) => e.same(_selNode!, n.id));
        } else {
          _connect(_selNode!, n.id);
        }
        _selNode = n.id;
        _changed();
      case EditTool.stairs:
      case EditTool.elevator:
        final res = await _verticalDialog(null,
            preset: _tool == EditTool.elevator ? NodeKind.elevator : NodeKind.stairs);
        if (res == null) return;
        _push();
        final n = NavNode(id: _id('n'), pos: _snap(p), kind: res.$1, verticalId: res.$2, name: res.$3);
        _f.nodes.add(n);
        final near = _nearestCorridor(n.pos, n.id);
        if (near != null && (near.pos - n.pos).distance < 120) _connect(n.id, near.id);
        _selNode = n.id;
        _changed();
      case EditTool.entrance:
        final name = await _textDialog('Название входа', 'Главный вход');
        if (name == null) return;
        _push();
        final n = NavNode(id: _id('n'), pos: _snap(p), kind: NodeKind.entrance, name: name);
        _f.nodes.add(n);
        final near = _nearestCorridor(n.pos, n.id);
        if (near != null && (near.pos - n.pos).distance < 120) _connect(n.id, near.id);
        _changed();
      case EditTool.delete:
        final n = _nodeAt(p);
        if (n != null && _showGraph) {
          _push();
          _f.nodes.removeWhere((x) => x.id == n.id);
          _f.edges.removeWhere((x) => x.touches(n.id));
          for (final s in _f.shapes) {
            if (s.doorNodeId == n.id) s.doorNodeId = null;
          }
          if (_selNode == n.id) _selNode = null;
          _changed();
          return;
        }
        final s = _shapeAt(p);
        if (s != null) {
          _push();
          _f.shapes.removeWhere((x) => x.id == s.id);
          _changed();
        }
      case EditTool.door:
        final n = _nodeAt(p, 24);
        final s = _f.shape(_doorFor);
        if (n != null && s != null) {
          _push();
          s.doorNodeId = n.id;
          _changed();
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Дверь для «${s.title}» указана')));
        }
        setState(() {
          _tool = EditTool.select;
          _doorFor = null;
        });
      case EditTool.point:
        // Маленькая метка-помещение: показывается иконкой, ищется по типу.
        _push();
        final c = _snap(p);
        const r = 10.0;
        final s = MapShape(
          id: _id('s'),
          kind: ShapeKind.room,
          points: [c.translate(-r, -r), c.translate(r, -r), c.translate(r, r), c.translate(-r, r)],
          category: PlaceCategory.water,
        );
        s.doorNodeId = _f.nearestNode(c)?.id;
        _f.shapes.add(s);
        _changed();
        await _editRoom(s);
      case EditTool.room:
      case EditTool.building:
      case EditTool.move:
        break;
    }
  }

  void _finishPolygon() {
    if (_draft.length < 3) return;
    _push();
    final s = MapShape(id: _id('s'), kind: ShapeKind.room, points: List.of(_draft));
    s.doorNodeId = _f.nearestNode(s.center)?.id;
    _f.shapes.add(s);
    _draft.clear();
    _changed();
    _editRoom(s);
  }

  // ---------------------------------------------------------------- диалоги
  Future<String?> _textDialog(String title, String hint, {String initial = ''}) {
    final ctrl = TextEditingController(text: initial);
    return showDialog<String>(
      context: context,
      builder: (d) => AlertDialog(
        title: Text(title),
        content: TextField(controller: ctrl, autofocus: true, decoration: InputDecoration(hintText: hint)),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, ctrl.text.trim()), child: const Text('OK')),
        ],
      ),
    );
  }

  /// Тип (лестница/лифт), id шахты и подпись. Одинаковый id на разных этажах = связь между этажами.
  Future<(NodeKind, String, String)?> _verticalDialog(NavNode? existing, {NodeKind preset = NodeKind.stairs}) {
    final c = context.read<CampusController>();
    final ids = <String>{
      for (final f in c.floors)
        for (final n in f.nodes)
          if (n.kind.isVertical && (n.verticalId ?? '').isNotEmpty) n.verticalId!,
      for (final n in _f.nodes)
        if (n.kind.isVertical && (n.verticalId ?? '').isNotEmpty) n.verticalId!,
    }.toList()
      ..sort();
    var kind = existing?.kind.isVertical == true ? existing!.kind : preset;
    final idCtrl = TextEditingController(text: existing?.verticalId ?? '');
    final nameCtrl = TextEditingController(text: existing?.name ?? '');
    return showDialog<(NodeKind, String, String)>(
      context: context,
      builder: (d) => StatefulBuilder(
        builder: (d, setSt) => AlertDialog(
          title: const Text('Лестница или лифт'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              SegmentedButton<NodeKind>(
                segments: const [
                  ButtonSegment(value: NodeKind.stairs, label: Text('Лестница'), icon: Icon(Icons.stairs)),
                  ButtonSegment(value: NodeKind.elevator, label: Text('Лифт'), icon: Icon(Icons.elevator)),
                ],
                selected: {kind},
                onSelectionChanged: (v) => setSt(() => kind = v.first),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: idCtrl,
                decoration: const InputDecoration(
                  labelText: 'ID шахты',
                  helperText: 'Одинаковый ID на разных этажах = это одна лестница',
                  helperMaxLines: 2,
                ),
              ),
              if (ids.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(spacing: 6, runSpacing: 6, children: [
                  for (final id in ids) ActionChip(label: Text(id), onPressed: () => setSt(() => idCtrl.text = id)),
                ]),
              ],
              const SizedBox(height: 12),
              TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Подпись (необязательно)')),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Отмена')),
            FilledButton(
              onPressed: () {
                if (idCtrl.text.trim().isEmpty) return;
                Navigator.pop(d, (kind, idCtrl.text.trim(), nameCtrl.text.trim()));
              },
              child: const Text('OK'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editNode(NavNode n) async {
    final action = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (s) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.radio_button_checked),
            title: Text(n.kind.label + (n.verticalId != null ? ' · ${n.verticalId}' : '')),
            subtitle: Text('Связей: ${_f.edges.where((e) => e.touches(n.id)).length}'
                '${n.name.isNotEmpty ? ' · ${n.name}' : ''}'),
          ),
          if (n.kind.isVertical)
            ListTile(
                leading: const Icon(Icons.edit),
                title: const Text('Изменить лестницу/лифт'),
                onTap: () => Navigator.pop(s, 'vertical')),
          if (n.kind == NodeKind.entrance)
            ListTile(
                leading: const Icon(Icons.edit), title: const Text('Переименовать'), onTap: () => Navigator.pop(s, 'rename')),
          ListTile(
            leading: const Icon(Icons.timeline),
            title: const Text('Продолжить коридор от этой точки'),
            onTap: () => Navigator.pop(s, 'chain'),
          ),
          ListTile(
            leading: const Icon(Icons.link_off),
            title: const Text('Удалить все связи точки'),
            onTap: () => Navigator.pop(s, 'unlink'),
          ),
          ListTile(
            leading: Icon(Icons.delete_outline, color: Theme.of(s).colorScheme.error),
            title: const Text('Удалить точку'),
            onTap: () => Navigator.pop(s, 'delete'),
          ),
        ]),
      ),
    );
    if (!mounted) return;
    switch (action) {
      case 'vertical':
        final r = await _verticalDialog(n);
        if (r == null) return;
        _push();
        n
          ..kind = r.$1
          ..verticalId = r.$2
          ..name = r.$3;
        _changed();
      case 'rename':
        final name = await _textDialog('Название входа', 'Главный вход', initial: n.name);
        if (name == null) return;
        _push();
        n.name = name;
        _changed();
      case 'chain':
        setState(() {
          _tool = EditTool.node;
          _selNode = n.id;
        });
      case 'unlink':
        _push();
        _f.edges.removeWhere((e) => e.touches(n.id));
        _changed();
      case 'delete':
        _push();
        _f.nodes.removeWhere((x) => x.id == n.id);
        _f.edges.removeWhere((x) => x.touches(n.id));
        for (final s in _f.shapes) {
          if (s.doorNodeId == n.id) s.doorNodeId = null;
        }
        _selNode = null;
        _changed();
    }
  }

  Future<void> _editBuilding(MapShape s) async {
    final del = await showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      builder: (sh) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const ListTile(leading: Icon(Icons.domain), title: Text('Часть здания (стены)')),
          ListTile(
            leading: Icon(Icons.delete_outline, color: Theme.of(sh).colorScheme.error),
            title: const Text('Удалить'),
            onTap: () => Navigator.pop(sh, true),
          ),
        ]),
      ),
    );
    if (del == true) {
      _push();
      _f.shapes.removeWhere((x) => x.id == s.id);
      _changed();
    }
  }

  Future<void> _editRoom(MapShape s) async {
    final c = context.read<CampusController>();
    final number = TextEditingController(text: s.number);
    final name = TextEditingController(text: s.name);
    final desc = TextEditingController(text: s.description);
    var cat = s.category;
    final result = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (sheet) => ListenableBuilder(
        listenable: c,
        builder: (sheet, _) => StatefulBuilder(builder: (sheet, setSt) {
        final staff = c.staffIn(s.id);
        final hasDoor = _f.node(s.doorNodeId) != null;
        return Padding(
          padding: EdgeInsets.fromLTRB(16, 0, 16, MediaQuery.viewInsetsOf(sheet).bottom + 16),
          child: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text('Помещение', style: Theme.of(sheet).textTheme.titleLarge),
              const SizedBox(height: 12),
              Row(children: [
                SizedBox(
                  width: 110,
                  child: TextField(controller: number, decoration: const InputDecoration(labelText: 'Номер')),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: DropdownButtonFormField<PlaceCategory>(
                    initialValue: cat,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Тип'),
                    items: [
                      for (final v in PlaceCategory.values)
                        DropdownMenuItem(
                          value: v,
                          child: Row(children: [
                            Icon(CategoryStyle.icon(v), size: 18),
                            const SizedBox(width: 8),
                            Flexible(child: Text(v.label, overflow: TextOverflow.ellipsis)),
                          ]),
                        ),
                    ],
                    onChanged: (v) => setSt(() => cat = v ?? cat),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              TextField(
                controller: name,
                decoration: const InputDecoration(
                  labelText: 'Название',
                  hintText: 'Деканат Школы ИТ и инженерии',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: desc,
                minLines: 2,
                maxLines: 4,
                decoration: const InputDecoration(
                  labelText: 'Описание',
                  hintText: 'Часы приёма, что здесь находится…',
                ),
              ),
              const SizedBox(height: 14),
              Text('Кто здесь работает', style: Theme.of(sheet).textTheme.titleSmall),
              for (final p in staff)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.person),
                  title: Text(p.fullName),
                  subtitle: p.position.isEmpty ? null : Text(p.position),
                  onTap: () => editStaff(context, p),
                ),
              TextButton.icon(
                onPressed: () => editStaff(context, null, presetRoom: RoomOption(_f.level, s)),
                icon: const Icon(Icons.person_add_alt),
                label: const Text('Добавить преподавателя в этот кабинет'),
              ),
              const Divider(),
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(hasDoor ? Icons.sensor_door : Icons.sensor_door_outlined,
                    color: hasDoor ? Colors.green : Theme.of(sheet).colorScheme.error),
                title: Text(hasDoor ? 'Дверь привязана к коридору' : 'Дверь не указана'),
                subtitle: const Text('От этой точки строится маршрут'),
                trailing: TextButton(onPressed: () => Navigator.pop(sheet, 'door'), child: const Text('Указать')),
              ),
              const SizedBox(height: 8),
              Row(children: [
                TextButton.icon(
                  onPressed: () => Navigator.pop(sheet, 'delete'),
                  icon: const Icon(Icons.delete_outline),
                  label: const Text('Удалить'),
                  style: TextButton.styleFrom(foregroundColor: Theme.of(sheet).colorScheme.error),
                ),
                const Spacer(),
                FilledButton(onPressed: () => Navigator.pop(sheet, 'save'), child: const Text('Готово')),
              ]),
            ]),
          ),
        );
      }),
      ),
    );
    if (!mounted) return;
    // любые изменения полей сохраняем, даже если закрыли свайпом
    final changed = number.text.trim() != s.number ||
        name.text.trim() != s.name ||
        desc.text.trim() != s.description ||
        cat != s.category;
    if (result == 'delete') {
      _push();
      _f.shapes.removeWhere((x) => x.id == s.id);
      _changed();
      return;
    }
    if (changed) {
      _push();
      s
        ..number = number.text.trim()
        ..name = name.text.trim()
        ..description = desc.text.trim()
        ..category = cat;
      _changed();
    }
    if (result == 'door') {
      setState(() {
        _showGraph = true;
        _doorFor = s.id;
        _tool = EditTool.door;
      });
    }
  }

  Future<void> _settings() async {
    final title = TextEditingController(text: _f.title);
    final mpu = TextEditingController(text: _f.metersPerUnit.toString());
    final w = TextEditingController(text: _f.width.round().toString());
    final h = TextEditingController(text: _f.height.round().toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Настройки этажа'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TextField(controller: title, decoration: const InputDecoration(labelText: 'Название')),
            const SizedBox(height: 8),
            TextField(
              controller: mpu,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              decoration: const InputDecoration(
                labelText: 'Метров в 1 единице холста',
                helperText: 'Нужно для расчёта минут в пути',
              ),
            ),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: TextField(controller: w, decoration: const InputDecoration(labelText: 'Ширина'))),
              const SizedBox(width: 8),
              Expanded(child: TextField(controller: h, decoration: const InputDecoration(labelText: 'Высота'))),
            ]),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Отмена')),
          FilledButton(onPressed: () => Navigator.pop(d, true), child: const Text('OK')),
        ],
      ),
    );
    if (ok != true) return;
    _push();
    _f.title = title.text.trim().isEmpty ? _f.title : title.text.trim();
    _f.metersPerUnit = double.tryParse(mpu.text.replaceAll(',', '.')) ?? _f.metersPerUnit;
    _f.width = double.tryParse(w.text) ?? _f.width;
    _f.height = double.tryParse(h.text) ?? _f.height;
    _changed();
  }

  void _check() {
    final noDoor = _f.rooms.where((s) => _f.node(s.doorNodeId) == null).toList();
    final lonely = _f.nodes.where((n) => !_f.edges.any((e) => e.touches(n.id))).toList();
    final noId = _f.nodes.where((n) => n.kind.isVertical && (n.verticalId ?? '').isEmpty).toList();
    // связность графа этажа
    final adj = <String, List<String>>{};
    for (final e in _f.edges) {
      adj.putIfAbsent(e.a, () => []).add(e.b);
      adj.putIfAbsent(e.b, () => []).add(e.a);
    }
    var parts = 0;
    final seen = <String>{};
    for (final n in _f.nodes) {
      if (seen.contains(n.id)) continue;
      parts++;
      final stack = [n.id];
      while (stack.isNotEmpty) {
        final x = stack.removeLast();
        if (!seen.add(x)) continue;
        stack.addAll(adj[x] ?? const []);
      }
    }
    showDialog<void>(
      context: context,
      builder: (d) => AlertDialog(
        title: const Text('Проверка этажа'),
        content: Text([
          'Помещений: ${_f.rooms.length}',
          'Без двери: ${noDoor.length}${noDoor.isEmpty ? '' : ' (${noDoor.take(8).map((s) => s.label.isEmpty ? s.title : s.label).join(', ')}…)'}',
          'Точек без связей: ${lonely.length}',
          'Лестниц/лифтов без ID: ${noId.length}',
          'Отдельных частей графа: $parts'
              '${parts > 1 ? '\n(части без лестниц между собой на этом этаже не соединены — это нормально, если они связаны через другой этаж)' : ''}',
        ].join('\n')),
        actions: [TextButton(onPressed: () => Navigator.pop(d), child: const Text('OK'))],
      ),
    );
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final c = context.read<CampusController>();
    final messenger = ScaffoldMessenger.of(context);
    try {
      await c.repo.saveFloor(_f.copy());
      _dirty = false;
      messenger.showSnackBar(const SnackBar(content: Text('Этаж сохранён — изменения увидят все пользователи')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Не удалось сохранить: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ---------------------------------------------------------------- подложка
  String get _bgKey => 'backdrop_L${widget.level}';

  Future<void> _loadBackdrop() async {
    final p = await SharedPreferences.getInstance();
    final raw = p.getString(_bgKey);
    if (raw == null) return;
    try {
      final j = jsonDecode(raw) as Map<String, dynamic>;
      final file = File(j['path'] as String);
      if (!await file.exists()) return;
      final size = await _imageSize(file);
      if (!mounted) return;
      setState(() => _bg = _Backdrop(file, size,
          left: (j['left'] as num).toDouble(),
          top: (j['top'] as num).toDouble(),
          scale: (j['scale'] as num).toDouble(),
          opacity: (j['opacity'] as num).toDouble()));
    } catch (_) {}
  }

  Future<void> _saveBackdrop() async {
    final p = await SharedPreferences.getInstance();
    final b = _bg;
    if (b == null) {
      await p.remove(_bgKey);
      return;
    }
    await p.setString(
        _bgKey,
        jsonEncode(
            {'path': b.file.path, 'left': b.left, 'top': b.top, 'scale': b.scale, 'opacity': b.opacity}));
  }

  Future<Size> _imageSize(File f) async {
    final codec = await ui.instantiateImageCodec(await f.readAsBytes());
    final frame = await codec.getNextFrame();
    return Size(frame.image.width.toDouble(), frame.image.height.toDouble());
  }

  Future<void> _pickBackdrop() async {
    final x = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (x == null) return;
    final dir = await getApplicationDocumentsDirectory();
    final file = await File(x.path).copy('${dir.path}/backdrop_L${widget.level}_${DateTime.now().millisecondsSinceEpoch}.img');
    final size = await _imageSize(file);
    // Скриншот 590 px шириной (как исходные) совмещаем автоматически: так строились стартовые планы.
    final b = size.width.round() == 590
        ? _Backdrop(file, size, left: -40, top: -840, scale: 2)
        : _Backdrop(file, size, scale: _f.width / size.width);
    setState(() => _bg = b);
    await _saveBackdrop();
    if (mounted) _backdropSheet();
  }

  void _backdropSheet() {
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      barrierColor: Colors.transparent,
      builder: (s) => StatefulBuilder(builder: (s, setSt) {
        final b = _bg;
        void upd(VoidCallback f) {
          f();
          setSt(() {});
          setState(() {});
          _saveBackdrop();
        }

        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Row(children: [
                Text('Фото-подложка', style: Theme.of(s).textTheme.titleMedium),
                const Spacer(),
                TextButton(onPressed: _pickBackdrop, child: Text(b == null ? 'Выбрать фото' : 'Заменить')),
                if (b != null)
                  IconButton(
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => upd(() => _bg = null),
                  ),
              ]),
              if (b == null)
                const Padding(
                  padding: EdgeInsets.all(8),
                  child: Text('Загрузите фото или скриншот плана этажа — по нему удобно обводить комнаты. '
                      'Фото видно только в редакторе на этом телефоне.'),
                )
              else ...[
                _slider('Прозрачность', b.opacity, 0.05, 1, (v) => upd(() => b.opacity = v)),
                _slider('Масштаб', b.scale, 0.2, 6, (v) => upd(() => b.scale = v)),
                _slider('Сдвиг X', b.left, -_f.width, _f.width, (v) => upd(() => b.left = v)),
                _slider('Сдвиг Y', b.top, -b.size.height * b.scale, _f.height, (v) => upd(() => b.top = v)),
              ],
            ]),
          ),
        );
      }),
    );
  }

  Widget _slider(String label, double v, double min, double max, ValueChanged<double> on) => Row(children: [
        SizedBox(width: 100, child: Text(label)),
        Expanded(child: Slider(value: v.clamp(min, max), min: min, max: max, onChanged: on)),
      ]);

  // ---------------------------------------------------------------- UI
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final b = _bg;
    return PopScope(
      canPop: !_dirty,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        final nav = Navigator.of(context);
        final leave = await showDialog<bool>(
          context: context,
          builder: (d) => AlertDialog(
            title: const Text('Есть несохранённые изменения'),
            content: const Text('Выйти без сохранения?'),
            actions: [
              TextButton(onPressed: () => Navigator.pop(d, false), child: const Text('Остаться')),
              TextButton(onPressed: () => Navigator.pop(d, true), child: const Text('Выйти')),
            ],
          ),
        );
        if (leave == true) {
          _dirty = false;
          nav.pop();
        }
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(_f.title),
          actions: [
            IconButton(tooltip: 'Отменить', onPressed: _undo.isEmpty ? null : _doUndo, icon: const Icon(Icons.undo)),
            PopupMenuButton<String>(
              onSelected: (v) {
                switch (v) {
                  case 'graph':
                    setState(() => _showGraph = !_showGraph);
                  case 'bg':
                    _bg == null ? _pickBackdrop() : _backdropSheet();
                  case 'settings':
                    _settings();
                  case 'check':
                    _check();
                  case 'fit':
                    _view.fitAll();
                }
              },
              itemBuilder: (_) => [
                CheckedPopupMenuItem(value: 'graph', checked: _showGraph, child: const Text('Показывать маршрутную сеть')),
                const PopupMenuItem(value: 'bg', child: Text('Фото-подложка')),
                const PopupMenuItem(value: 'check', child: Text('Проверить этаж')),
                const PopupMenuItem(value: 'settings', child: Text('Настройки этажа')),
                const PopupMenuItem(value: 'fit', child: Text('Показать весь этаж')),
              ],
            ),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: FilledButton(
                onPressed: (!_dirty || _saving) ? null : _save,
                child: _saving
                    ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                    : const Text('Сохранить'),
              ),
            ),
          ],
        ),
        body: Column(children: [
          Container(
            width: double.infinity,
            color: _tool == EditTool.door ? cs.tertiaryContainer : cs.surfaceContainerHigh,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: Text(_tool.hint, style: TextStyle(color: cs.onSurfaceVariant)),
          ),
          Expanded(
            child: Stack(children: [
              Positioned.fill(
                child: ColoredBox(
                  color: cs.surfaceContainerLow,
                  child: MapView(
                    floor: _f,
                    controller: _view,
                    panEnabled: !_tool.draws,
                    overlay: MapOverlay(
                      showNodes: _showGraph,
                      showEdges: _showGraph,
                      selectedNodeId: _selNode,
                      draft: _draft,
                      draftClosed: _tool != EditTool.polygon,
                      highlight: _doorFor,
                    ),
                    background: b == null
                        ? null
                        : Positioned(
                            left: b.left,
                            top: b.top,
                            width: b.size.width * b.scale,
                            height: b.size.height * b.scale,
                            child: IgnorePointer(
                              child: Opacity(opacity: b.opacity, child: Image.file(b.file, fit: BoxFit.fill)),
                            ),
                          ),
                    onPointerDown: _onDown,
                    onPointerMove: _onMove,
                    onPointerUp: _onUp,
                  ),
                ),
              ),
              if (_tool == EditTool.polygon && _draft.isNotEmpty)
                Positioned(
                  top: 12,
                  right: 12,
                  child: Row(children: [
                    FilledButton.tonal(
                        onPressed: () => setState(() => _draft.removeLast()), child: const Text('Назад')),
                    const SizedBox(width: 8),
                    FilledButton(
                        onPressed: _draft.length >= 3 ? _finishPolygon : null, child: Text('Готово (${_draft.length})')),
                  ]),
                ),
            ]),
          ),
          Material(
            elevation: 8,
            color: cs.surface,
            child: SafeArea(
              top: false,
              child: SizedBox(
                height: 76,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  children: [
                    for (final t in EditTool.values.where((t) => t != EditTool.door))
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 2),
                        child: InkWell(
                          borderRadius: BorderRadius.circular(14),
                          onTap: () => setState(() {
                            _tool = t;
                            _draft.clear();
                            _doorFor = null;
                            if (t != EditTool.node && t != EditTool.edge) _selNode = null;
                          }),
                          child: Container(
                            width: 72,
                            decoration: BoxDecoration(
                              color: _tool == t ? cs.primaryContainer : Colors.transparent,
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                              Icon(t.icon, color: _tool == t ? cs.onPrimaryContainer : cs.onSurfaceVariant),
                              const SizedBox(height: 4),
                              Text(t.label,
                                  style: TextStyle(
                                    fontSize: 11,
                                    color: _tool == t ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                                  )),
                            ]),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
