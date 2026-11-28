import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../models/campus.dart';
import '../../routing/pathfinder.dart';

/// Цвет и иконка для категории места.
class CategoryStyle {
  static IconData icon(PlaceCategory c) => switch (c) {
        PlaceCategory.classroom => Icons.class_outlined,
        PlaceCategory.lecture => Icons.school_outlined,
        PlaceCategory.lab => Icons.computer,
        PlaceCategory.office => Icons.person_outline,
        PlaceCategory.dean => Icons.account_balance_outlined,
        PlaceCategory.wc => Icons.wc,
        PlaceCategory.wcMale => Icons.man,
        PlaceCategory.wcFemale => Icons.woman,
        PlaceCategory.food => Icons.restaurant,
        PlaceCategory.coffee => Icons.local_cafe,
        PlaceCategory.water => Icons.water_drop_outlined,
        PlaceCategory.library => Icons.local_library_outlined,
        PlaceCategory.coworking => Icons.groups_outlined,
        PlaceCategory.medical => Icons.medical_services_outlined,
        PlaceCategory.hall => Icons.meeting_room_outlined,
        PlaceCategory.service => Icons.lock_outline,
        PlaceCategory.other => Icons.place_outlined,
      };

  static Color tint(PlaceCategory c) => switch (c) {
        PlaceCategory.wc => const Color(0xFFE57399),
        PlaceCategory.wcMale => const Color(0xFF4F8FE0),
        PlaceCategory.wcFemale => const Color(0xFFE5739F),
        PlaceCategory.food => const Color(0xFFF2A541),
        PlaceCategory.coffee => const Color(0xFF8D5B3E),
        PlaceCategory.water => const Color(0xFF4FC3F7),
        PlaceCategory.library => const Color(0xFF8D6E63),
        PlaceCategory.coworking => const Color(0xFF66BB6A),
        PlaceCategory.medical => const Color(0xFFE57373),
        PlaceCategory.dean => const Color(0xFF7E57C2),
        PlaceCategory.office => const Color(0xFF26A69A),
        PlaceCategory.lecture => const Color(0xFF5C6BC0),
        PlaceCategory.lab => const Color(0xFF29B6F6),
        PlaceCategory.hall => const Color(0xFFAED581),
        PlaceCategory.service => const Color(0xFF9E9E9E),
        PlaceCategory.classroom || PlaceCategory.other => const Color(0xFF90A4AE),
      };

  /// Категории, которые на карте показываются иконкой, а не номером.
  static bool showsIcon(PlaceCategory c) => const {
        PlaceCategory.wc,
        PlaceCategory.wcMale,
        PlaceCategory.wcFemale,
        PlaceCategory.food,
        PlaceCategory.coffee,
        PlaceCategory.water,
        PlaceCategory.library,
        PlaceCategory.coworking,
        PlaceCategory.medical,
        PlaceCategory.dean,
      }.contains(c);
}

/// Что дополнительно рисовать поверх плана.
class MapOverlay {
  const MapOverlay({
    this.highlight,
    this.route,
    this.startPoint,
    this.endPoint,
    this.showNodes = false,
    this.showEdges = false,
    this.selectedNodeId,
    this.draft = const [],
    this.draftClosed = false,
  });

  final String? highlight;
  final RouteSegment? route;
  final Offset? startPoint;
  final Offset? endPoint;

  // для редактора
  final bool showNodes;
  final bool showEdges;
  final String? selectedNodeId;
  final List<Offset> draft;
  final bool draftClosed;
}

/// Общий контур главного корпуса на холсте (все этажи) — для подписей улиц.
const campusFootprint = Rect.fromLTRB(58, 48, 1104, 1140);

class FloorPainter extends CustomPainter {
  FloorPainter({required this.floor, required this.overlay, required this.scheme});

  final FloorMap floor;
  final MapOverlay overlay;
  final ColorScheme scheme;

  static final _unionCache = Expando<Path>();

  /// Сбросить кэш контура здания (после правки фигур в редакторе).
  static void invalidate(FloorMap f) => _unionCache[f] = null;

  Path _buildingPath() {
    final cached = _unionCache[floor];
    if (cached != null) return cached;
    Path? acc;
    for (final s in floor.shapes.where((s) => s.kind == ShapeKind.building)) {
      final p = s.toPath();
      acc = acc == null ? p : Path.combine(PathOperation.union, acc, p);
    }
    final res = acc ?? Path();
    _unionCache[floor] = res;
    return res;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final dark = scheme.brightness == Brightness.dark;
    final wall = dark ? const Color(0xFFE6E9EF) : const Color(0xFF1B1F27);
    final floorFill = dark ? const Color(0xFF232832) : Colors.white;

    // 1. Здание: общий контур (объединение всех фигур «building»)
    final building = _buildingPath();
    canvas.drawPath(building, Paint()..color = floorFill);

    // 1b. Улицы вокруг корпуса
    // Улицы рисуем по общему контуру корпуса (а не этажа), чтобы на 5 этаже
    // «Казыбек би» не оказалась над маленьким блоком на стороне Толе би.
    _streets(canvas, building.getBounds().expandToInclude(campusFootprint), dark);

    // 2. Помещения
    final roomStroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4
      ..color = wall.withValues(alpha: 0.55);
    for (final s in floor.rooms) {
      final path = s.toPath();
      final base = CategoryStyle.tint(s.category);
      canvas.drawPath(path, Paint()..color = base.withValues(alpha: dark ? 0.22 : 0.16));
      canvas.drawPath(path, roomStroke);
    }

    // 3. Стены поверх
    canvas.drawPath(
      building,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 6
        ..strokeJoin = StrokeJoin.miter
        ..color = wall,
    );

    // 4. Выбранное место
    final hl = floor.shape(overlay.highlight);
    if (hl != null) {
      final p = hl.toPath();
      canvas.drawPath(p, Paint()..color = scheme.primary.withValues(alpha: 0.35));
      canvas.drawPath(
          p,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 3
            ..color = scheme.primary);
    }

    // 5. Подписи
    for (final s in floor.rooms) {
      _label(canvas, s, wall, highlighted: s.id == overlay.highlight);
    }

    // 6. Лестницы, лифты, входы
    for (final n in floor.nodes) {
      if (n.kind == NodeKind.corridor) continue;
      _nodeIcon(canvas, n);
    }

    // 7. Редактор: граф
    if (overlay.showEdges) {
      final ep = Paint()
        ..color = Colors.deepOrange.withValues(alpha: 0.8)
        ..strokeWidth = 2.5;
      for (final e in floor.edges) {
        final a = floor.node(e.a), b = floor.node(e.b);
        if (a != null && b != null) canvas.drawLine(a.pos, b.pos, ep);
      }
    }
    if (overlay.showNodes) {
      for (final n in floor.nodes) {
        final sel = n.id == overlay.selectedNodeId;
        canvas.drawCircle(n.pos, sel ? 8 : 5, Paint()..color = sel ? Colors.red : Colors.deepOrange);
        canvas.drawCircle(
            n.pos,
            sel ? 8 : 5,
            Paint()
              ..style = PaintingStyle.stroke
              ..strokeWidth = 1.5
              ..color = Colors.white);
      }
    }
    if (overlay.draft.isNotEmpty) {
      final path = Path()..moveTo(overlay.draft.first.dx, overlay.draft.first.dy);
      for (final p in overlay.draft.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      if (overlay.draftClosed) path.close();
      canvas.drawPath(path, Paint()..color = scheme.tertiary.withValues(alpha: 0.2));
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.5
            ..color = scheme.tertiary);
      for (final p in overlay.draft) {
        canvas.drawCircle(p, 4, Paint()..color = scheme.tertiary);
      }
    }

    // 8. Маршрут
    final r = overlay.route;
    if (r != null && r.points.length >= 2) {
      final path = Path()..moveTo(r.points.first.dx, r.points.first.dy);
      for (final p in r.points.skip(1)) {
        path.lineTo(p.dx, p.dy);
      }
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 11
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = Colors.white);
      canvas.drawPath(
          path,
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = 6.5
            ..strokeCap = StrokeCap.round
            ..strokeJoin = StrokeJoin.round
            ..color = scheme.primary);
      if (r.exitKind != null && r.nextLevel != null) {
        _badge(canvas, r.points.last, r.exitKind == NodeKind.elevator ? Icons.elevator : Icons.stairs,
            '${r.nextLevel! > floor.level ? '↑' : '↓'} ${r.nextLevel}', scheme.primary);
      }
    }
    if (overlay.startPoint != null) _pin(canvas, overlay.startPoint!, 'A', const Color(0xFF2E9D57));
    if (overlay.endPoint != null) _pin(canvas, overlay.endPoint!, 'Б', scheme.primary);
  }

  /// Подписи улиц с четырёх сторон (ориентация как на эвакуационных планах КБТУ).
  void _streets(Canvas canvas, Rect b, bool dark) {
    if (b.isEmpty) return;
    final color = dark ? const Color(0xFF8FA3BF) : const Color(0xFF6B7A90);
    TextPainter tp(String t) => TextPainter(
          textDirection: TextDirection.ltr,
          text: TextSpan(
            text: t,
            style: TextStyle(color: color, fontSize: 22, fontWeight: FontWeight.w600, letterSpacing: 1.5),
          ),
        )..layout();
    const gap = 26.0;
    final line = Paint()
      ..color = color.withValues(alpha: 0.35)
      ..strokeWidth = 2;
    // север — ул. Казыбек би
    var p = tp('ул. Казыбек би');
    canvas.drawLine(Offset(b.left, b.top - gap + 4), Offset(b.right, b.top - gap + 4), line);
    p.paint(canvas, Offset(b.center.dx - p.width / 2, b.top - gap - p.height));
    // юг — ул. Толе би
    p = tp('ул. Толе би');
    canvas.drawLine(Offset(b.left, b.bottom + gap - 4), Offset(b.right, b.bottom + gap - 4), line);
    p.paint(canvas, Offset(b.center.dx - p.width / 2, b.bottom + gap));
    // запад — ул. Абылай хана
    p = tp('ул. Абылай хана');
    canvas.drawLine(Offset(b.left - gap + 4, b.top), Offset(b.left - gap + 4, b.bottom), line);
    canvas.save();
    canvas.translate(b.left - gap - p.height, b.center.dy + p.width / 2);
    canvas.rotate(-math.pi / 2);
    p.paint(canvas, Offset.zero);
    canvas.restore();
    // восток — ул. Панфилова
    p = tp('ул. Панфилова');
    canvas.drawLine(Offset(b.right + gap - 4, b.top), Offset(b.right + gap - 4, b.bottom), line);
    canvas.save();
    canvas.translate(b.right + gap + p.height, b.center.dy - p.width / 2);
    canvas.rotate(math.pi / 2);
    p.paint(canvas, Offset.zero);
    canvas.restore();
  }

  void _label(Canvas canvas, MapShape s, Color color, {required bool highlighted}) {
    final b = s.bounds;
    final c = s.center;
    if (CategoryStyle.showsIcon(s.category) && s.number.isEmpty) {
      final size = math.max(math.min(math.min(b.width, b.height) * 0.6, 26.0), 13.0);
      _icon(canvas, CategoryStyle.icon(s.category), c, size, CategoryStyle.tint(s.category));
      return;
    }
    final text = s.label;
    if (text.isEmpty) return;
    final vertical = b.height > b.width * 1.5;
    final along = vertical ? b.height : b.width;
    final across = vertical ? b.width : b.height;
    var fs = math.min(across * 0.55, 15.0);
    final tp = TextPainter(textDirection: TextDirection.ltr, maxLines: 1);
    for (var i = 0; i < 6; i++) {
      tp.text = TextSpan(
        text: text,
        style: TextStyle(
          fontSize: fs,
          fontWeight: highlighted ? FontWeight.w800 : FontWeight.w600,
          color: highlighted ? scheme.primary : color.withValues(alpha: 0.85),
        ),
      );
      tp.layout();
      if (tp.width <= along * 0.9) break;
      fs *= 0.85;
    }
    if (fs < 4) return;
    canvas.save();
    canvas.translate(c.dx, c.dy);
    if (vertical) canvas.rotate(-math.pi / 2);
    tp.paint(canvas, Offset(-tp.width / 2, -tp.height / 2));
    canvas.restore();
  }

  void _icon(Canvas canvas, IconData icon, Offset c, double size, Color color) {
    final tp = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
        text: String.fromCharCode(icon.codePoint),
        style: TextStyle(fontFamily: icon.fontFamily, package: icon.fontPackage, fontSize: size, color: color),
      ),
    )..layout();
    tp.paint(canvas, c - Offset(tp.width / 2, tp.height / 2));
  }

  void _nodeIcon(Canvas canvas, NavNode n) {
    final (icon, color) = switch (n.kind) {
      NodeKind.stairs => (Icons.stairs, const Color(0xFF2E7D32)),
      NodeKind.elevator => (Icons.elevator, const Color(0xFF1565C0)),
      NodeKind.entrance => (Icons.door_front_door, const Color(0xFF2E9D57)),
      NodeKind.corridor => (Icons.circle, Colors.grey),
    };
    canvas.drawCircle(n.pos, 11, Paint()..color = color);
    _icon(canvas, icon, n.pos, 15, Colors.white);
  }

  void _pin(Canvas canvas, Offset p, String letter, Color color) {
    canvas.drawCircle(p, 17, Paint()..color = Colors.white);
    canvas.drawCircle(p, 14, Paint()..color = color);
    final tp = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
          text: letter, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
    )..layout();
    tp.paint(canvas, p - Offset(tp.width / 2, tp.height / 2));
  }

  void _badge(Canvas canvas, Offset p, IconData icon, String text, Color color) {
    final tp = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
          text: text, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w800)),
    )..layout();
    final w = 30 + tp.width + 12;
    final rect = RRect.fromRectAndRadius(Rect.fromCenter(center: p.translate(0, -30), width: w, height: 30),
        const Radius.circular(15));
    canvas.drawRRect(rect.inflate(2), Paint()..color = Colors.white);
    canvas.drawRRect(rect, Paint()..color = color);
    _icon(canvas, icon, Offset(rect.left + 17, rect.center.dy), 17, Colors.white);
    tp.paint(canvas, Offset(rect.left + 30, rect.center.dy - tp.height / 2));
  }

  @override
  bool shouldRepaint(FloorPainter old) => true;
}

/// Управление видом карты извне: «покажи эту комнату».
class MapViewController extends ChangeNotifier {
  Rect? _focus;
  bool _exact = false;
  bool _fitAll = false;

  /// Показать область. [exact] — без запаса вокруг (для маршрута), иначе с контекстом (для комнаты).
  void focus(Rect r, {bool exact = false}) {
    _focus = r;
    _exact = exact;
    _fitAll = false;
    notifyListeners();
  }

  void fitAll() {
    _focus = null;
    _fitAll = true;
    notifyListeners();
  }
}

/// Масштабируемая карта одного этажа.
class MapView extends StatefulWidget {
  const MapView({
    super.key,
    required this.floor,
    this.overlay = const MapOverlay(),
    this.controller,
    this.onTap,
    this.panEnabled = true,
    this.background,
    this.onPointerDown,
    this.onPointerMove,
    this.onPointerUp,
    this.padding = EdgeInsets.zero,
  });

  /// Сколько места по краям закрыто панелями — карта центрируется в оставшейся области.
  final EdgeInsets padding;

  final FloorMap floor;
  final MapOverlay overlay;
  final MapViewController? controller;
  final ValueChanged<Offset>? onTap;
  final bool panEnabled;

  /// Подложка (в редакторе — фото плана). Должна быть Positioned.
  final Widget? background;

  // сырые события указателя в координатах холста (для инструментов редактора)
  final ValueChanged<PointerEvent>? onPointerDown;
  final ValueChanged<PointerEvent>? onPointerMove;
  final ValueChanged<PointerEvent>? onPointerUp;

  @override
  State<MapView> createState() => _MapViewState();
}

class _MapViewState extends State<MapView> with SingleTickerProviderStateMixin {
  final _tc = TransformationController();
  late final AnimationController _anim =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 450));
  Animation<Matrix4>? _tween;
  Size _viewport = Size.zero;
  bool _didFit = false;
  int? _activePointer;
  int _pointers = 0;

  @override
  void initState() {
    super.initState();
    widget.controller?.addListener(_onController);
    _anim.addListener(() {
      if (_tween != null) _tc.value = _tween!.value;
    });
  }

  @override
  void didUpdateWidget(MapView old) {
    super.didUpdateWidget(old);
    if (old.controller != widget.controller) {
      old.controller?.removeListener(_onController);
      widget.controller?.addListener(_onController);
    }
    if (old.floor.level != widget.floor.level) _didFit = false;
  }

  @override
  void dispose() {
    widget.controller?.removeListener(_onController);
    _anim.dispose();
    _tc.dispose();
    super.dispose();
  }

  Rect _contentBounds() {
    Rect? r;
    for (final s in widget.floor.shapes) {
      final b = s.bounds;
      r = r == null ? b : r.expandToInclude(b);
    }
    // с запасом под подписи улиц
    return (r ?? Offset.zero & Size(widget.floor.width, widget.floor.height)).inflate(40);
  }

  Matrix4 _matrixFor(Rect target, {double pad = 0.9, double maxScale = 4}) {
    if (_viewport.isEmpty) return Matrix4.identity();
    final p = widget.padding;
    var area = Rect.fromLTRB(p.left, p.top, _viewport.width - p.right, _viewport.height - p.bottom);
    if (area.width < 100 || area.height < 100) area = Offset.zero & _viewport;
    final s = math.min(
      math.min(area.width / target.width, area.height / target.height) * pad,
      maxScale,
    );
    final tx = area.center.dx - target.center.dx * s;
    final ty = area.center.dy - target.center.dy * s;
    return Matrix4(s, 0, 0, 0, 0, s, 0, 0, 0, 0, 1, 0, tx, ty, 0, 1);
  }

  void _animateTo(Matrix4 m) {
    _tween = Matrix4Tween(begin: _tc.value, end: m).animate(CurvedAnimation(parent: _anim, curve: Curves.easeInOut));
    _anim.forward(from: 0);
  }

  void _onController() {
    final c = widget.controller!;
    if (c._fitAll) {
      _animateTo(_matrixFor(_contentBounds()));
    } else if (c._focus != null) {
      // показываем комнату с запасом вокруг, чтобы был виден коридор
      final r = c._focus!;
      if (c._exact) {
        _animateTo(_matrixFor(r, pad: 0.92, maxScale: 3.5));
        return;
      }
      final side = math.max(math.max(r.width, r.height) * 3, 260.0);
      _animateTo(_matrixFor(Rect.fromCenter(center: r.center, width: side, height: side), maxScale: 3.5));
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final f = widget.floor;
    return LayoutBuilder(builder: (context, box) {
      _viewport = box.biggest;
      if (!_didFit) {
        _didFit = true;
        _tc.value = _matrixFor(_contentBounds());
      }
      Widget canvas = SizedBox(
        width: f.width,
        height: f.height,
        child: Stack(clipBehavior: Clip.none, children: [
          if (widget.background != null) widget.background!,
          Positioned.fill(
            child: RepaintBoundary(
              child: CustomPaint(painter: FloorPainter(floor: f, overlay: widget.overlay, scheme: scheme)),
            ),
          ),
        ]),
      );
      if (widget.onPointerDown != null) {
        canvas = Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (e) {
            _pointers++;
            if (_pointers == 1) {
              _activePointer = e.pointer;
              widget.onPointerDown!(e);
            } else {
              _activePointer = null; // второй палец — это зум, рисование отменяем
            }
          },
          onPointerMove: (e) {
            if (e.pointer == _activePointer) widget.onPointerMove?.call(e);
          },
          onPointerUp: (e) {
            _pointers = math.max(0, _pointers - 1);
            if (e.pointer == _activePointer) widget.onPointerUp?.call(e);
            _activePointer = null;
          },
          onPointerCancel: (e) {
            _pointers = math.max(0, _pointers - 1);
            _activePointer = null;
          },
          child: canvas,
        );
      } else if (widget.onTap != null) {
        canvas = GestureDetector(onTapUp: (d) => widget.onTap!(d.localPosition), child: canvas);
      }
      return InteractiveViewer(
        transformationController: _tc,
        constrained: false,
        minScale: 0.1,
        maxScale: 8,
        panEnabled: widget.panEnabled,
        boundaryMargin: const EdgeInsets.all(800),
        child: canvas,
      );
    });
  }
}
